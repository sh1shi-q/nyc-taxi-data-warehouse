--   04_transform_staging.sql
--   Task 5 (ETL) - STEP 2: TRANSFORM 

USE NYCTaxi_Staging;
GO

PRINT '=== TRANSFORM START ===';
DECLARE @RawCount INT, @AfterDedup INT, @AfterMissing INT, @AfterCleanse INT, @FinalCount INT;
SELECT @RawCount = COUNT(*) FROM dbo.stg_yellow_trips;
PRINT CONCAT('Raw row count (stg_yellow_trips): ', @RawCount);

--   DUPLICATE REMOVAL

IF OBJECT_ID('tempdb..#dedup') IS NOT NULL DROP TABLE #dedup;

SELECT *
INTO #dedup
FROM (
    SELECT
        t.*,
        ROW_NUMBER() OVER (
            PARTITION BY
                t.VendorID,
                t.tpep_pickup_datetime,
                t.tpep_dropoff_datetime,
                t.PULocationID,
                t.DOLocationID
            ORDER BY (SELECT NULL)         
        ) AS rn
    FROM dbo.stg_yellow_trips t
) x
WHERE rn = 1;

SELECT @AfterDedup = COUNT(*) FROM #dedup;
PRINT CONCAT('After duplicate removal: ', @AfterDedup,
             '  (removed ', @RawCount - @AfterDedup, ' duplicate rows)');


--  MISSING VALUE HANDLING

IF OBJECT_ID('tempdb..#missing_handled') IS NOT NULL DROP TABLE #missing_handled;

SELECT
    *,
    -- fill soft gaps with defaults instead of dropping the row
    ISNULL(passenger_count, 1)                    AS passenger_count_filled,
    ISNULL(RatecodeID, 99)                        AS RatecodeID_filled,        -- 99 = Unknown, per rate-code reference
    ISNULL(NULLIF(LTRIM(RTRIM(store_and_fwd_flag)), ''), 'N') AS store_and_fwd_flag_filled,
    ISNULL(congestion_surcharge, 0)               AS congestion_surcharge_filled
INTO #missing_handled
FROM #dedup
WHERE tpep_pickup_datetime  IS NOT NULL   -- hard requirement: no time grain without this
  AND tpep_dropoff_datetime IS NOT NULL
  AND PULocationID           IS NOT NULL  -- hard requirement: no location grain without this
  AND DOLocationID           IS NOT NULL;

SELECT @AfterMissing = COUNT(*) FROM #missing_handled;
PRINT CONCAT('After missing-value handling: ', @AfterMissing,
             '  (dropped ', @AfterDedup - @AfterMissing, ' rows with no pickup/dropoff time or location)');


--  DATA CLEANSING / OUTLIER FILTERING

IF OBJECT_ID('tempdb..#cleansed') IS NOT NULL DROP TABLE #cleansed;

SELECT *
INTO #cleansed
FROM #missing_handled
WHERE
    fare_amount  > 0                                   
    AND trip_distance  > 0
    AND trip_distance  <= 100                           
    AND total_amount   > 0
    AND tpep_dropoff_datetime > tpep_pickup_datetime   
    AND DATEDIFF(MINUTE, tpep_pickup_datetime, tpep_dropoff_datetime) > 0
    AND DATEDIFF(MINUTE, tpep_pickup_datetime, tpep_dropoff_datetime) <= 180 
    AND passenger_count_filled BETWEEN 1 AND 8;          

SELECT @AfterCleanse = COUNT(*) FROM #cleansed;
PRINT CONCAT('After cleansing/outlier filtering: ', @AfterCleanse,
             '  (removed ', @AfterMissing - @AfterCleanse, ' invalid/outlier rows)');


--   STANDARDISATION + DATA TYPE CONVERSION + DERIVED ATTRIBUTES

IF OBJECT_ID('dbo.stg_yellow_trips_clean', 'U') IS NOT NULL DROP TABLE dbo.stg_yellow_trips_clean;

SELECT
    -- ---- natural keys, standardised ----
    CAST(VendorID AS INT)                                   AS VendorID,
    CAST(RatecodeID_filled AS INT)                          AS RatecodeID,
    CAST(PULocationID AS INT)                               AS PULocationID,
    CAST(DOLocationID AS INT)                                AS DOLocationID,
    CAST(payment_type AS INT)                               AS PaymentTypeID,
    UPPER(LTRIM(RTRIM(store_and_fwd_flag_filled)))          AS StoreAndFwdFlag,  

    -- ---- timestamps, standardised to DATETIME2(0) ----
    CAST(tpep_pickup_datetime  AS DATETIME2(0))             AS PickupDateTime,
    CAST(tpep_dropoff_datetime AS DATETIME2(0))             AS DropoffDateTime,

    -- ---- measures, type-converted to DECIMAL for currency accuracy ----
    CAST(passenger_count_filled AS SMALLINT)                AS PassengerCount,
    CAST(trip_distance          AS DECIMAL(8,2))            AS TripDistanceMiles,
    CAST(fare_amount            AS DECIMAL(10,2))           AS FareAmount,
    CAST(ISNULL(extra, 0)              AS DECIMAL(10,2))    AS ExtraAmount,
    CAST(ISNULL(mta_tax, 0)            AS DECIMAL(10,2))    AS MtaTax,
    CAST(ISNULL(tip_amount, 0)         AS DECIMAL(10,2))    AS TipAmount,
    CAST(ISNULL(tolls_amount, 0)       AS DECIMAL(10,2))    AS TollsAmount,
    CAST(ISNULL(improvement_surcharge, 0) AS DECIMAL(10,2)) AS ImprovementSurcharge,
    CAST(congestion_surcharge_filled   AS DECIMAL(10,2))    AS CongestionSurcharge,
    CAST(total_amount           AS DECIMAL(10,2))           AS TotalAmount,

    -- ---- derived attributes ----
    DATEDIFF(MINUTE, tpep_pickup_datetime, tpep_dropoff_datetime)     AS TripDurationMinutes,

    CASE
        WHEN DATEPART(HOUR, tpep_pickup_datetime) BETWEEN 5  AND 11 THEN 'Morning'
        WHEN DATEPART(HOUR, tpep_pickup_datetime) BETWEEN 12 AND 16 THEN 'Afternoon'
        WHEN DATEPART(HOUR, tpep_pickup_datetime) BETWEEN 17 AND 20 THEN 'Evening'
        ELSE 'Night'
    END                                                                 AS TimePeriod,

    CASE
        WHEN (DATEPART(HOUR, tpep_pickup_datetime) BETWEEN 7 AND 9
              OR DATEPART(HOUR, tpep_pickup_datetime) BETWEEN 16 AND 18)
             AND DATEPART(WEEKDAY, tpep_pickup_datetime) NOT IN (1, 7)  -- 1=Sunday, 7=Saturday
        THEN CAST(1 AS BIT) ELSE CAST(0 AS BIT)
    END                                                                 AS IsRushHour,

    CASE WHEN DATEPART(WEEKDAY, tpep_pickup_datetime) IN (1, 7)
         THEN CAST(1 AS BIT) ELSE CAST(0 AS BIT)
    END                                                                 AS IsWeekend,

    CAST(FORMAT(tpep_pickup_datetime, 'yyyyMMdd') AS INT)              AS PickupDateKey,    -- FK to DimDate (Load step)
    CAST(FORMAT(tpep_pickup_datetime, 'HHmm') AS INT)                  AS PickupTimeKey,    -- FK to DimTime (Load step)
    CAST(FORMAT(tpep_dropoff_datetime, 'yyyyMMdd') AS INT)             AS DropoffDateKey,   -- FK to DimDate (Load step)
    CAST(FORMAT(tpep_dropoff_datetime, 'HHmm') AS INT)                 AS DropoffTimeKey    -- FK to DimTime (Load step)

INTO dbo.stg_yellow_trips_clean
FROM #cleansed;

SELECT @FinalCount = COUNT(*) FROM dbo.stg_yellow_trips_clean;
PRINT CONCAT('Final clean row count (stg_yellow_trips_clean): ', @FinalCount);
GO

--   SECTION 5: TRANSFORMATION SUMMARY (for the report)

SELECT
    'Raw extract'                  AS stage, COUNT(*) AS row_count FROM dbo.stg_yellow_trips
UNION ALL
SELECT 'After duplicate removal',  (SELECT COUNT(*) FROM dbo.stg_yellow_trips) -- placeholder row; see PRINT log above for exact stage counts
WHERE 1 = 0
UNION ALL
SELECT 'After transform (clean)', COUNT(*) FROM dbo.stg_yellow_trips_clean;
GO

--   SECTION 6: LOOKUP VALIDATION (NOT integration - see note at top of script)

PRINT '--- Orphan check: VendorID not present in stg_vendors ---';
SELECT DISTINCT c.VendorID
FROM dbo.stg_yellow_trips_clean c
LEFT JOIN dbo.stg_vendors v ON v.VendorID = c.VendorID
WHERE v.VendorID IS NULL;

PRINT '--- Orphan check: RatecodeID not present in stg_rate_codes ---';
SELECT DISTINCT c.RatecodeID
FROM dbo.stg_yellow_trips_clean c
LEFT JOIN dbo.stg_rate_codes r ON r.RateCodeID = c.RatecodeID
WHERE r.RateCodeID IS NULL;

PRINT '--- Orphan check: PULocationID / DOLocationID not present in stg_taxi_zone ---';
SELECT DISTINCT loc.LocationID, 'Pickup'  AS side
FROM (SELECT DISTINCT PULocationID AS LocationID FROM dbo.stg_yellow_trips_clean) loc
LEFT JOIN dbo.stg_taxi_zone z ON z.LocationID = loc.LocationID
WHERE z.LocationID IS NULL
UNION ALL
SELECT DISTINCT loc.LocationID, 'Dropoff'
FROM (SELECT DISTINCT DOLocationID AS LocationID FROM dbo.stg_yellow_trips_clean) loc
LEFT JOIN dbo.stg_taxi_zone z ON z.LocationID = loc.LocationID
WHERE z.LocationID IS NULL;
GO

--   SECTION 7: AGGREGATION (sanity-check only, not part of the fact grain)
  
SELECT
    CAST(PickupDateTime AS DATE) AS TripDate,
    COUNT(*)                     AS TripCount,
    AVG(FareAmount)              AS AvgFare,
    AVG(TripDurationMinutes)     AS AvgDurationMinutes,
    SUM(TotalAmount)             AS TotalRevenue
FROM dbo.stg_yellow_trips_clean
GROUP BY CAST(PickupDateTime AS DATE)
ORDER BY TripDate;

PRINT '=== TRANSFORM COMPLETE ===';
