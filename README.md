# NYC Yellow Taxi Data Warehouse and BI Dashboards

End-to-end data warehousing project on NYC TLC Yellow Taxi trips (April 2026): Python/SQL Server ETL, star schema, two data marts and Power BI dashboards.

IT3021 Data Warehousing and Business Intelligence, SLIIT

## Links
- [Project report](report/project_report.pdf)

## What it covers
- **Sources:** TLC trip records (Parquet), taxi zone lookup (CSV/Excel), vendor and rate code reference (JSON)
- **ETL:** Python extracts to CSV, then T-SQL BULK INSERT into a staging database, then transform and load
- **Warehouse:** star schema with `FactTaxiTrip` and 6 dimensions (Date, Time, Location, Vendor, RateCode, PaymentType)
- **Data marts:** Operations/Fleet and Revenue/Finance
- **Dashboards:** Power BI Executive Summary, Trend Analysis and Interactive Analysis

## Key results
- 3,831,240 raw trips cleaned to 3,643,597 fact rows, with zero orphaned foreign keys
- Total collected about $109.4M, of which only about 70% is fare
- Manhattan accounts for about 78% of revenue

## Dashboards
![Executive Summary](dashboards/executive_summary.png)

## How to run
1. Download the April 2026 Yellow Taxi Parquet file from the [NYC TLC site](https://www.nyc.gov/site/tlc/about/tlc-trip-record-data.page)
2. `pip install -r requirements.txt` and run `etl/01_extract_to_staging_files.py`
3. Run the SQL scripts in `sql/` in numeric order in SQL Server Management Studio