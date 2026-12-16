"""
Task 5 (ETL) - EXTRACT
=======================================================
Converts the three raw sources into flat CSV files that SQL Server (SSMS) can
bulk-load into STAGING tables, and auto-generates the SQL scripts to do it.

    Source                              -> Output CSV(s)                     -> Staging table(s)
    ----------------------------------------------------------------------------------------------
    Yellow Taxi trips  (.parquet)       -> stg_yellow_trips.csv              -> stg_yellow_trips
    Taxi Zone Lookup   (.csv)           -> stg_taxi_zone.csv                 -> stg_taxi_zone
    Vendor/RateCode    (.json)          -> stg_<json_key>.csv (one per key)  -> stg_<json_key>

"""

import json
import os
import re
import sys
from pathlib import Path

import pandas as pd

# =============================================================================
# CONFIG - edit these paths for your machine
# =============================================================================
PARQUET_FILE = r"C:\DWBI_Project\yellow_tripdata_2026-04.parquet"
ZONE_CSV_FILE = r"C:\DWBI_Project\taxi_zone_lookup.csv"
JSON_FILE = r"C:\DWBI_Project\vendor_ratecode_reference.json"


OUTPUT_DIR = r"C:\DW_Staging"

STAGING_DB = "NYCTaxi_Staging"      # database that will hold the staging tables
BATCH_ROWS = 500_000                # parquet is streamed in batches to save RAM

if len(sys.argv) == 5:
    PARQUET_FILE, ZONE_CSV_FILE, JSON_FILE, OUTPUT_DIR = sys.argv[1:5]


# =============================================================================
# Helpers
# =============================================================================
def clean_name(name: str) -> str:
    """Make a safe SQL identifier: letters/digits/underscore only."""
    name = re.sub(r"[^0-9a-zA-Z_]+", "_", str(name)).strip("_")
    return name if name and not name[0].isdigit() else f"c_{name}"


def sql_path(filename: str) -> str:
    """Windows-style path for use inside BULK INSERT."""
    return OUTPUT_DIR.rstrip("\\/") + "\\" + filename


def arrow_to_sql(t) -> str:
    """Map a pyarrow type to a SQL Server type (staging = loose, raw types)."""
    import pyarrow as pa

    if pa.types.is_boolean(t):
        return "BIT"
    if pa.types.is_integer(t):
        if t.bit_width <= 16:
            return "SMALLINT" if pa.types.is_signed_integer(t) else "INT"
        if t.bit_width <= 32:
            return "INT" if pa.types.is_signed_integer(t) else "BIGINT"
        return "BIGINT"
    if pa.types.is_floating(t):
        return "FLOAT"
    if pa.types.is_decimal(t):
        return f"DECIMAL({t.precision},{t.scale})"
    if pa.types.is_timestamp(t):
        return "DATETIME2(3)"
    if pa.types.is_date(t):
        return "DATE"
    return "NVARCHAR(255)"


def pandas_to_sql(s: pd.Series) -> str:
    """Map a pandas column to a SQL Server type (used for the CSV / JSON sources)."""
    if pd.api.types.is_bool_dtype(s):
        return "BIT"
    if pd.api.types.is_integer_dtype(s):
        return "BIGINT" if s.dropna().abs().max() > 2_147_483_647 else "INT"
    if pd.api.types.is_float_dtype(s):
        return "FLOAT"
    if pd.api.types.is_datetime64_any_dtype(s):
        return "DATETIME2(3)"
    longest = int(s.dropna().astype(str).str.len().max() or 0)
    return "NVARCHAR(255)" if longest <= 255 else "NVARCHAR(MAX)"


def write_csv(df: pd.DataFrame, path: Path, header: bool = True, mode: str = "w") -> None:
    # utf-8 (no BOM) + '\n' row terminator so BULK INSERT can read it deterministically
    df.to_csv(
        path,
        index=False,
        header=header,
        mode=mode,
        encoding="utf-8",
        lineterminator="\n",
        date_format="%Y-%m-%d %H:%M:%S",
    )


def ddl_for(table: str, cols: list[tuple[str, str]]) -> str:
    body = ",\n".join(f"    [{c}] {t} NULL" for c, t in cols)
    return (
        f"IF OBJECT_ID('dbo.{table}', 'U') IS NOT NULL DROP TABLE dbo.{table};\n"
        f"CREATE TABLE dbo.{table} (\n{body}\n);\nGO\n"
    )


# =============================================================================
# EXTRACT 1 - Yellow Taxi trips (.parquet)  ->  CSV, streamed in batches
# =============================================================================
def extract_parquet(out_dir: Path):
    import pyarrow as pa
    import pyarrow.parquet as pq

    table_name = "stg_yellow_trips"
    pf = pq.ParquetFile(PARQUET_FILE)
    schema = pf.schema_arrow
    expected_rows = pf.metadata.num_rows

    cols = [(clean_name(f.name), arrow_to_sql(f.type)) for f in schema]
    print(f"\n[parquet] {Path(PARQUET_FILE).name}")
    print(f"          {expected_rows:,} rows, {len(cols)} columns")
    for (c, t), f in zip(cols, schema):
        print(f"          - {c:<28} {f.type!s:<22} -> {t}")

    # Read ints/bools as nullable Int64 so NULLs never turn "1" into "1.0"
    def mapper(t):
        if pa.types.is_integer(t) or pa.types.is_boolean(t):
            return pd.Int64Dtype()
        return None

    out_path = out_dir / f"{table_name}.csv"
    written = 0
    first = True
    for batch in pf.iter_batches(batch_size=BATCH_ROWS):
        df = batch.to_pandas(types_mapper=mapper)
        df.columns = [c for c, _ in cols]
        write_csv(df, out_path, header=first, mode="w" if first else "a")
        first = False
        written += len(df)
        print(f"          ... {written:,} / {expected_rows:,} rows written", end="\r")
    print(f"\n          -> {out_path}  ({written:,} rows)")

    return table_name, cols, written


# =============================================================================
# EXTRACT 2 - Taxi Zone Lookup (.csv)  ->  CSV
# =============================================================================
def extract_zone_csv(out_dir: Path):
    table_name = "stg_taxi_zone"
    
    df = pd.read_csv(ZONE_CSV_FILE, keep_default_na=False, na_values=[""])
    df.columns = [clean_name(c) for c in df.columns]

    cols = [(c, pandas_to_sql(df[c])) for c in df.columns]
    out_path = out_dir / f"{table_name}.csv"
    write_csv(df, out_path)

    print(f"\n[csv]     {Path(ZONE_CSV_FILE).name}")
    print(f"          {len(df):,} rows, columns: {list(df.columns)}")
    print(f"          -> {out_path}")
    return [(table_name, cols, len(df))]


# =============================================================================
# EXTRACT 3 - Vendor / RateCode reference (.json)  ->  one CSV per top-level key
# =============================================================================
def json_to_tables(obj) -> dict[str, pd.DataFrame]:
    """
    Flattens the JSON into one DataFrame per top-level key. Handles:
      - {"vendors": [ {..}, {..} ], "rate_codes": [ {..} ]}     (lists of records)
      - {"rate_codes": {"1": "Standard rate", "2": "JFK"}}      (code -> description map)
      - a bare top-level list of records
    Scalar top-level values (e.g. "source": "TLC") are treated as metadata and skipped.
    """
    tables: dict[str, pd.DataFrame] = {}
    if isinstance(obj, list):
        tables["reference"] = pd.json_normalize(obj)
        return tables

    for key, val in obj.items():
        if isinstance(val, list):
            tables[key] = pd.json_normalize(val)
        elif isinstance(val, dict):
            if all(not isinstance(v, (dict, list)) for v in val.values()):
                tables[key] = pd.DataFrame({"code": list(val.keys()), "description": list(val.values())})
            else:
                tables[key] = (
                    pd.DataFrame.from_dict(val, orient="index").rename_axis("code").reset_index()
                )
        else:
            print(f"          (skipping scalar/metadata key '{key}': {val!r})")
    return tables


def extract_json(out_dir: Path):
    with open(JSON_FILE, "r", encoding="utf-8") as fh:
        raw = json.load(fh)

    print(f"\n[json]    {Path(JSON_FILE).name}")
    tables = json_to_tables(raw)
    results = []
    for key, df in tables.items():
        table_name = f"stg_{clean_name(key).lower()}"
        df.columns = [clean_name(c) for c in df.columns]
        cols = [(c, pandas_to_sql(df[c])) for c in df.columns]
        out_path = out_dir / f"{table_name}.csv"
        write_csv(df, out_path)
        print(f"          key '{key}' -> {table_name}: {len(df):,} rows, columns: {list(df.columns)}")
        print(f"          -> {out_path}")
        results.append((table_name, cols, len(df)))
    return results


# =============================================================================
# Generate the SQL scripts for SSMS
# =============================================================================
def write_sql_scripts(out_dir: Path, staged: list):
    # ---------- 02_create_staging_tables.sql ----------
    lines = [
        "-- =====================================================================",
        "-- 02_create_staging_tables.sql   (AUTO-GENERATED by 01_extract_to_staging_files.py)",
        "-- Creates the STAGING database and one raw table per source file.",
        "-- Run this FIRST in SSMS (Ctrl+A, then F5).",
        "-- =====================================================================",
        f"IF DB_ID('{STAGING_DB}') IS NULL CREATE DATABASE {STAGING_DB};",
        "GO",
        f"USE {STAGING_DB};",
        "GO\n",
    ]
    for table, cols, _ in staged:
        lines.append(ddl_for(table, cols))
    (out_dir / "02_create_staging_tables.sql").write_text("\n".join(lines), encoding="utf-8")

    # ---------- 03_bulk_load_staging.sql ----------
    lines = [
        "-- =====================================================================",
        "-- 03_bulk_load_staging.sql   (AUTO-GENERATED by 01_extract_to_staging_files.py)",
        "-- Loads each CSV into its staging table. Run AFTER 02_create_staging_tables.sql.",
        "-- The file paths are read by the SQL Server service, so the CSVs must be on",
        "-- the same machine as SQL Server, in a folder it can read (e.g. C:\\DW_Staging).",
        "-- =====================================================================",
        f"USE {STAGING_DB};",
        "GO\n",
    ]
    for table, _, _ in staged:
        lines.append(
            f"TRUNCATE TABLE dbo.{table};\n"
            f"BULK INSERT dbo.{table}\n"
            f"FROM '{sql_path(table + '.csv')}'\n"
            f"WITH (\n"
            f"    FORMAT          = 'CSV',\n"
            f"    FIRSTROW        = 2,            -- skip header row\n"
            f"    FIELDTERMINATOR = ',',\n"
            f"    ROWTERMINATOR   = '0x0a',\n"
            f"    CODEPAGE        = '65001',      -- UTF-8\n"
            f"    KEEPNULLS,                      -- empty field = NULL\n"
            f"    TABLOCK\n"
            f");\nGO\n"
        )

    lines.append("-- ---------------------------------------------------------------------")
    lines.append("-- VALIDATION: rows loaded must equal rows extracted from the source file")
    lines.append("-- ---------------------------------------------------------------------")
    checks = [
        f"SELECT '{t}' AS staging_table, (SELECT COUNT(*) FROM dbo.{t}) AS rows_loaded, "
        f"{n} AS rows_in_source_file" for t, _, n in staged
    ]
    lines.append("\nUNION ALL\n".join(checks) + ";\nGO")
    (out_dir / "03_bulk_load_staging.sql").write_text("\n".join(lines) + "\n", encoding="utf-8")


# =============================================================================
# Main
# =============================================================================
def main():
    out_dir = Path(OUTPUT_DIR)
    out_dir.mkdir(parents=True, exist_ok=True)

    staged = []
    staged.append(extract_parquet(out_dir))
    staged.extend(extract_zone_csv(out_dir))
    staged.extend(extract_json(out_dir))

    write_sql_scripts(out_dir, staged)

    print("\n" + "=" * 70)
    print("EXTRACT COMPLETE - staging tables to be created in SSMS:")
    for t, c, n in staged:
        print(f"   {t:<24} {len(c):>3} columns  {n:>12,} rows")
    print("=" * 70)
    print(f"Next: open SSMS and run, in order:\n"
          f"   1) {out_dir / '02_create_staging_tables.sql'}\n"
          f"   2) {out_dir / '03_bulk_load_staging.sql'}")


if __name__ == "__main__":
    main()
