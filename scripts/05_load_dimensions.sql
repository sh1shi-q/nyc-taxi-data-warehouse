--  05_load_dimensions.sql
--  IT3101 DWBI Assignment - Task 5 (ETL) - STEP 3a: LOAD (dimensions)

USE NYCTaxi_DW;
GO

PRINT '=== LOAD DIMENSIONS START ===';

IF OBJECT_ID('dbo.FactTaxiTrip', 'U') IS NOT NULL
    DELETE FROM FactTaxiTrip;


--   1. DimDate

DELETE FROM DimDate;

INSERT INTO DimDate (DateKey, FullDate, DayOfMonth, DayName, MonthNumber, MonthName, Quarter, Year, IsWeekend)
VALUES (-1, '1900-01-01', 1, 'Unknown', 0, 'Unknown', 0, 0, CAST(0 AS BIT));


;WITH Tally AS (
    SELECT TOP (60) ROW_NUMBER() OVER (ORDER BY (SELECT NULL)) - 1 AS n
    FROM sys.all_objects a CROSS JOIN sys.all_objects b
),
Dates AS (
    SELECT DATEADD(DAY, n, '2026-03-30') AS FullDate   -- 3-day buffer before April
    FROM Tally
    WHERE DATEADD(DAY, n, '2026-03-30') <= '2026-05-03' -- 3-day buffer after April
)
INSERT INTO DimDate (DateKey, FullDate, DayOfMonth, DayName, MonthNumber, MonthName, Quarter, Year, IsWeekend)
SELECT
    CAST(FORMAT(FullDate, 'yyyyMMdd') AS INT)   AS DateKey,
    FullDate,
    DATEPART(DAY, FullDate)                     AS DayOfMonth,
    DATENAME(WEEKDAY, FullDate)                 AS DayName,
    DATEPART(MONTH, FullDate)                   AS MonthNumber,
    DATENAME(MONTH, FullDate)                   AS MonthName,
    DATEPART(QUARTER, FullDate)                 AS Quarter,
    DATEPART(YEAR, FullDate)                    AS Year,
    CASE WHEN DATEPART(WEEKDAY, FullDate) IN (1, 7) THEN CAST(1 AS BIT) ELSE CAST(0 AS BIT) END AS IsWeekend
FROM Dates;

DECLARE @DimDateCount INT = (SELECT COUNT(*) FROM DimDate);
PRINT CONCAT('DimDate rows: ', @DimDateCount);


 --  2. DimTime

DELETE FROM DimTime;

INSERT INTO DimTime (TimeKey, HourOfDay, MinuteOfHour, TimePeriod, IsRushHour)
VALUES (-1, -1, -1, 'Unknown', CAST(0 AS BIT));


;WITH Tally AS (
    SELECT TOP (1440) ROW_NUMBER() OVER (ORDER BY (SELECT NULL)) - 1 AS n
    FROM sys.all_objects a CROSS JOIN sys.all_objects b
)
INSERT INTO DimTime (TimeKey, HourOfDay, MinuteOfHour, TimePeriod, IsRushHour)
SELECT
    (n / 60) * 100 + (n % 60)                                   AS TimeKey,
    n / 60                                                      AS HourOfDay,
    n % 60                                                      AS MinuteOfHour,
    CASE
        WHEN n / 60 BETWEEN 5  AND 11 THEN 'Morning'
        WHEN n / 60 BETWEEN 12 AND 16 THEN 'Afternoon'
        WHEN n / 60 BETWEEN 17 AND 20 THEN 'Evening'
        ELSE 'Night'
    END                                                          AS TimePeriod,
    CASE WHEN (n / 60 BETWEEN 7 AND 9) OR (n / 60 BETWEEN 16 AND 18)
         THEN CAST(1 AS BIT) ELSE CAST(0 AS BIT) END             AS IsRushHour
FROM Tally;

DECLARE @DimTimeCount INT = (SELECT COUNT(*) FROM DimTime);
PRINT CONCAT('DimTime rows: ', @DimTimeCount);


--   3. DimLocation

DELETE FROM DimLocation;

INSERT INTO DimLocation (LocationKey, LocationID, Borough, Zone, ServiceZone)
VALUES (-1, -1, 'Unknown', 'Unknown', NULL);   -- catches orphan LocationIDs at fact-load time

INSERT INTO DimLocation (LocationKey, LocationID, Borough, Zone, ServiceZone)
SELECT
    ROW_NUMBER() OVER (ORDER BY LocationID)   AS LocationKey,
    LocationID,
    ISNULL(NULLIF(LTRIM(RTRIM(Borough)), ''), 'Unknown')  AS Borough,
    ISNULL(NULLIF(LTRIM(RTRIM(Zone)), ''), 'Unknown')     AS Zone,
    NULLIF(LTRIM(RTRIM(service_zone)), '')                AS ServiceZone
FROM NYCTaxi_Staging.dbo.stg_taxi_zone;

DECLARE @DimLocationCount INT = (SELECT COUNT(*) FROM DimLocation);
PRINT CONCAT('DimLocation rows: ', @DimLocationCount);


/* =============================================================================
   4. DimVendor
   -----------------------------------------------------------------------------
   Sourced from stg_vendors (from vendor_ratecode_reference.json).
   ============================================================================= */
DELETE FROM DimVendor;

INSERT INTO DimVendor (VendorKey, VendorID, VendorName)
VALUES (-1, -1, 'Unknown');

INSERT INTO DimVendor (VendorKey, VendorID, VendorName)
SELECT
    ROW_NUMBER() OVER (ORDER BY VendorID)   AS VendorKey,
    VendorID,
    VendorName
FROM NYCTaxi_Staging.dbo.stg_vendors;

DECLARE @DimVendorCount INT = (SELECT COUNT(*) FROM DimVendor);
PRINT CONCAT('DimVendor rows: ', @DimVendorCount);


--   5. DimRateCode
  
DELETE FROM DimRateCode;

INSERT INTO DimRateCode (RateCodeKey, RateCodeID, RateDescription)
VALUES (-1, -1, 'Unknown');

INSERT INTO DimRateCode (RateCodeKey, RateCodeID, RateDescription)
SELECT
    ROW_NUMBER() OVER (ORDER BY RateCodeID)   AS RateCodeKey,
    RateCodeID,
    RateDescription
FROM NYCTaxi_Staging.dbo.stg_rate_codes;

DECLARE @DimRateCodeCount INT = (SELECT COUNT(*) FROM DimRateCode);
PRINT CONCAT('DimRateCode rows: ', @DimRateCodeCount);


--   6. DimPaymentType
   
DELETE FROM DimPaymentType;

INSERT INTO DimPaymentType (PaymentTypeKey, PaymentTypeID, PaymentDescription)
VALUES
    (-1, -1, 'Unknown'),
    (0,  0,  'Flex Fare trip'),
    (1,  1,  'Credit card'),
    (2,  2,  'Cash'),
    (3,  3,  'No charge'),
    (4,  4,  'Dispute'),
    (5,  5,  'Unknown'),
    (6,  6,  'Voided trip');

DECLARE @DimPaymentTypeCount INT = (SELECT COUNT(*) FROM DimPaymentType);
PRINT CONCAT('DimPaymentType rows: ', @DimPaymentTypeCount);

PRINT '=== LOAD DIMENSIONS COMPLETE ===';
GO
