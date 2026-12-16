--  06_load_fact.sql
--  Task 5 (ETL) - LOAD (fact table)

USE NYCTaxi_DW;
GO

PRINT '=== LOAD FACT START ===';
DECLARE @CleanCount BIGINT;
SELECT @CleanCount = COUNT(*) FROM NYCTaxi_Staging.dbo.stg_yellow_trips_clean;
PRINT CONCAT('Rows available in stg_yellow_trips_clean: ', @CleanCount);

TRUNCATE TABLE FactTaxiTrip;

INSERT INTO FactTaxiTrip (
    TripKey,
    PickupDateKey, DropoffDateKey,
    PickupTimeKey, DropoffTimeKey,
    PickupLocationKey, DropoffLocationKey,
    VendorKey, RateCodeKey, PaymentTypeKey,
    PassengerCount, TripDistance, FareAmount, ExtraCharges, MtaTax,
    TipAmount, TollsAmount, ImprovementSurcharge, TotalAmount, TripDurationMinutes
)
SELECT
    ROW_NUMBER() OVER (ORDER BY c.PickupDateTime, c.VendorID)   AS TripKey,

    ISNULL(dd_pu.DateKey, -1)              AS PickupDateKey,
    ISNULL(dd_do.DateKey, -1)              AS DropoffDateKey,

    ISNULL(dt_pu.TimeKey, -1)              AS PickupTimeKey,
    ISNULL(dt_do.TimeKey, -1)              AS DropoffTimeKey,

    ISNULL(dl_pu.LocationKey, -1)          AS PickupLocationKey,
    ISNULL(dl_do.LocationKey, -1)          AS DropoffLocationKey,

    ISNULL(dv.VendorKey, -1)               AS VendorKey,
    ISNULL(drc.RateCodeKey, -1)            AS RateCodeKey,
    ISNULL(dpt.PaymentTypeKey, -1)         AS PaymentTypeKey,

    c.PassengerCount,
    c.TripDistanceMiles                    AS TripDistance,
    c.FareAmount,
    c.ExtraAmount                          AS ExtraCharges,
    c.MtaTax,
    c.TipAmount,
    c.TollsAmount,
    c.ImprovementSurcharge,
    c.TotalAmount,
    c.TripDurationMinutes

FROM NYCTaxi_Staging.dbo.stg_yellow_trips_clean c

LEFT JOIN DimDate     dd_pu ON dd_pu.DateKey     = c.PickupDateKey
LEFT JOIN DimDate     dd_do ON dd_do.DateKey     = c.DropoffDateKey
LEFT JOIN DimTime     dt_pu ON dt_pu.TimeKey     = c.PickupTimeKey
LEFT JOIN DimTime     dt_do ON dt_do.TimeKey     = c.DropoffTimeKey
LEFT JOIN DimLocation dl_pu ON dl_pu.LocationID  = c.PULocationID
LEFT JOIN DimLocation dl_do ON dl_do.LocationID  = c.DOLocationID
LEFT JOIN DimVendor   dv    ON dv.VendorID       = c.VendorID
LEFT JOIN DimRateCode drc   ON drc.RateCodeID    = c.RatecodeID
LEFT JOIN DimPaymentType dpt ON dpt.PaymentTypeID = c.PaymentTypeID;

DECLARE @FactCount BIGINT;
SELECT @FactCount = COUNT(*) FROM FactTaxiTrip;
PRINT CONCAT('FactTaxiTrip rows loaded: ', @FactCount);
GO


--   VALIDATION 1: row count reconciliation

SELECT
    (SELECT COUNT(*) FROM NYCTaxi_Staging.dbo.stg_yellow_trips_clean) AS clean_staging_rows,
    (SELECT COUNT(*) FROM FactTaxiTrip)                                   AS fact_table_rows,
    CASE WHEN (SELECT COUNT(*) FROM NYCTaxi_Staging.dbo.stg_yellow_trips_clean)
            = (SELECT COUNT(*) FROM FactTaxiTrip)
         THEN 'MATCH' ELSE 'MISMATCH - investigate' END                  AS result;


--   VALIDATION 2: no orphaned foreign keys

SELECT 'PickupDateKey'     AS check_name, COUNT(*) AS orphan_count FROM FactTaxiTrip f LEFT JOIN DimDate d ON d.DateKey = f.PickupDateKey WHERE d.DateKey IS NULL
UNION ALL
SELECT 'DropoffDateKey',       COUNT(*) FROM FactTaxiTrip f LEFT JOIN DimDate d ON d.DateKey = f.DropoffDateKey WHERE d.DateKey IS NULL
UNION ALL
SELECT 'PickupTimeKey',        COUNT(*) FROM FactTaxiTrip f LEFT JOIN DimTime t ON t.TimeKey = f.PickupTimeKey WHERE t.TimeKey IS NULL
UNION ALL
SELECT 'DropoffTimeKey',       COUNT(*) FROM FactTaxiTrip f LEFT JOIN DimTime t ON t.TimeKey = f.DropoffTimeKey WHERE t.TimeKey IS NULL
UNION ALL
SELECT 'PickupLocationKey',    COUNT(*) FROM FactTaxiTrip f LEFT JOIN DimLocation l ON l.LocationKey = f.PickupLocationKey WHERE l.LocationKey IS NULL
UNION ALL
SELECT 'DropoffLocationKey',   COUNT(*) FROM FactTaxiTrip f LEFT JOIN DimLocation l ON l.LocationKey = f.DropoffLocationKey WHERE l.LocationKey IS NULL
UNION ALL
SELECT 'VendorKey',            COUNT(*) FROM FactTaxiTrip f LEFT JOIN DimVendor v ON v.VendorKey = f.VendorKey WHERE v.VendorKey IS NULL
UNION ALL
SELECT 'RateCodeKey',          COUNT(*) FROM FactTaxiTrip f LEFT JOIN DimRateCode r ON r.RateCodeKey = f.RateCodeKey WHERE r.RateCodeKey IS NULL
UNION ALL
SELECT 'PaymentTypeKey',       COUNT(*) FROM FactTaxiTrip f LEFT JOIN DimPaymentType p ON p.PaymentTypeKey = f.PaymentTypeKey WHERE p.PaymentTypeKey IS NULL;


--   VALIDATION 3: how many trips landed on the "Unknown" (-1) member
   
SELECT
    SUM(CASE WHEN VendorKey = -1 THEN 1 ELSE 0 END)         AS unknown_vendor,
    SUM(CASE WHEN RateCodeKey = -1 THEN 1 ELSE 0 END)       AS unknown_ratecode,
    SUM(CASE WHEN PickupLocationKey = -1 THEN 1 ELSE 0 END) AS unknown_pickup_location,
    SUM(CASE WHEN DropoffLocationKey = -1 THEN 1 ELSE 0 END) AS unknown_dropoff_location,
    SUM(CASE WHEN PaymentTypeKey = -1 THEN 1 ELSE 0 END)    AS unknown_payment_type
FROM FactTaxiTrip;

PRINT '=== LOAD FACT COMPLETE ===';
