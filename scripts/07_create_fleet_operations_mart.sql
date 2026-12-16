--   07_create_fleet_operations_mart.sql
-- Task 6: Data Mart Development
   
USE NYCTaxi_DW;
GO

PRINT '=== FLEET/OPERATIONS MART BUILD START ===';

IF NOT EXISTS (SELECT 1 FROM sys.schemas WHERE name = 'fleetops')
    EXEC('CREATE SCHEMA fleetops');
GO

--   TABLE 1: fleetops.FactZoneHourDemand
  
IF OBJECT_ID('fleetops.FactZoneHourDemand', 'U') IS NOT NULL DROP TABLE fleetops.FactZoneHourDemand;

CREATE TABLE fleetops.FactZoneHourDemand (
    SummaryKey              INT             NOT NULL IDENTITY(1,1),
    DateKey                  INT             NOT NULL,
    HourOfDay                 SMALLINT        NOT NULL,
    PickupLocationKey          INT             NOT NULL,

    TripCount                   INT             NOT NULL,
    TotalPassengers                INT             NOT NULL,
    AvgTripDurationMinutes            DECIMAL(8,2)    NOT NULL,
    AvgTripDistance                     DECIMAL(8,2)    NOT NULL,
    RushHourTripCount                     INT             NOT NULL,

    CONSTRAINT PK_FactZoneHourDemand PRIMARY KEY (SummaryKey),
    CONSTRAINT FK_ZHD_Date    FOREIGN KEY (DateKey)         REFERENCES DimDate (DateKey),
    CONSTRAINT FK_ZHD_Location FOREIGN KEY (PickupLocationKey) REFERENCES DimLocation (LocationKey)
);
GO

INSERT INTO fleetops.FactZoneHourDemand (
    DateKey, HourOfDay, PickupLocationKey,
    TripCount, TotalPassengers, AvgTripDurationMinutes, AvgTripDistance, RushHourTripCount
)
SELECT
    f.PickupDateKey                                             AS DateKey,
    dt.HourOfDay,
    f.PickupLocationKey,
    COUNT(*)                                                    AS TripCount,
    SUM(ISNULL(f.PassengerCount, 0))                            AS TotalPassengers,
    CAST(AVG(CAST(f.TripDurationMinutes AS FLOAT)) AS DECIMAL(8,2)) AS AvgTripDurationMinutes,
    CAST(AVG(f.TripDistance) AS DECIMAL(8,2))                   AS AvgTripDistance,
    SUM(CASE WHEN dt.IsRushHour = 1 THEN 1 ELSE 0 END)          AS RushHourTripCount
FROM FactTaxiTrip f
JOIN DimTime dt ON dt.TimeKey = f.PickupTimeKey
GROUP BY f.PickupDateKey, dt.HourOfDay, f.PickupLocationKey;

DECLARE @ZHDRows INT = (SELECT COUNT(*) FROM fleetops.FactZoneHourDemand);
PRINT CONCAT('fleetops.FactZoneHourDemand rows: ', @ZHDRows);

CREATE INDEX IX_ZHD_DateHour ON fleetops.FactZoneHourDemand (DateKey, HourOfDay);
CREATE INDEX IX_ZHD_Location ON fleetops.FactZoneHourDemand (PickupLocationKey);
GO


--   TABLE 2: fleetops.FactZoneSupplyDemand

IF OBJECT_ID('fleetops.FactZoneSupplyDemand', 'U') IS NOT NULL DROP TABLE fleetops.FactZoneSupplyDemand;

CREATE TABLE fleetops.FactZoneSupplyDemand (
    SummaryKey       INT             NOT NULL IDENTITY(1,1),
    DateKey           INT             NOT NULL,
    LocationKey        INT             NOT NULL,

    PickupCount          INT             NOT NULL,   -- demand: trips starting here
    DropoffCount           INT             NOT NULL,   -- supply: trips ending here
    NetImbalance              INT             NOT NULL,   -- DropoffCount - PickupCount

    CONSTRAINT PK_FactZoneSupplyDemand PRIMARY KEY (SummaryKey),
    CONSTRAINT FK_ZSD_Date     FOREIGN KEY (DateKey)     REFERENCES DimDate (DateKey),
    CONSTRAINT FK_ZSD_Location FOREIGN KEY (LocationKey) REFERENCES DimLocation (LocationKey)
);
GO

;WITH Pickups AS (
    SELECT PickupDateKey AS DateKey, PickupLocationKey AS LocationKey, COUNT(*) AS PickupCount
    FROM FactTaxiTrip
    GROUP BY PickupDateKey, PickupLocationKey
),
Dropoffs AS (
    SELECT DropoffDateKey AS DateKey, DropoffLocationKey AS LocationKey, COUNT(*) AS DropoffCount
    FROM FactTaxiTrip
    GROUP BY DropoffDateKey, DropoffLocationKey
)
INSERT INTO fleetops.FactZoneSupplyDemand (DateKey, LocationKey, PickupCount, DropoffCount, NetImbalance)
SELECT
    COALESCE(p.DateKey, d.DateKey)         AS DateKey,
    COALESCE(p.LocationKey, d.LocationKey) AS LocationKey,
    ISNULL(p.PickupCount, 0)               AS PickupCount,
    ISNULL(d.DropoffCount, 0)              AS DropoffCount,
    ISNULL(d.DropoffCount, 0) - ISNULL(p.PickupCount, 0) AS NetImbalance
FROM Pickups p
FULL OUTER JOIN Dropoffs d
    ON d.DateKey = p.DateKey AND d.LocationKey = p.LocationKey;

DECLARE @ZSDRows INT = (SELECT COUNT(*) FROM fleetops.FactZoneSupplyDemand);
PRINT CONCAT('fleetops.FactZoneSupplyDemand rows: ', @ZSDRows);

CREATE INDEX IX_ZSD_Date     ON fleetops.FactZoneSupplyDemand (DateKey);
CREATE INDEX IX_ZSD_Location ON fleetops.FactZoneSupplyDemand (LocationKey);
GO


--   REPORTING VIEWS

-- Peak demand windows: total trips by hour of day, across all zones/dates
IF OBJECT_ID('fleetops.vw_PeakDemandWindows', 'V') IS NOT NULL DROP VIEW fleetops.vw_PeakDemandWindows;
GO
CREATE VIEW fleetops.vw_PeakDemandWindows AS
SELECT
    HourOfDay,
    SUM(TripCount)                                    AS TotalTrips,
    CAST(AVG(AvgTripDurationMinutes) AS DECIMAL(8,2))  AS AvgTripDurationMinutes
FROM fleetops.FactZoneHourDemand
GROUP BY HourOfDay;
GO

-- Demand by zone and borough
IF OBJECT_ID('fleetops.vw_DemandByZone', 'V') IS NOT NULL DROP VIEW fleetops.vw_DemandByZone;
GO
CREATE VIEW fleetops.vw_DemandByZone AS
SELECT
    dl.Borough,
    dl.Zone,
    SUM(z.TripCount)                                   AS TotalTrips,
    CAST(AVG(z.AvgTripDurationMinutes) AS DECIMAL(8,2)) AS AvgTripDurationMinutes
FROM fleetops.FactZoneHourDemand z
JOIN DimLocation dl ON dl.LocationKey = z.PickupLocationKey
GROUP BY dl.Borough, dl.Zone;
GO

-- Underserved zones: zones where trips consistently start more than they end
IF OBJECT_ID('fleetops.vw_UnderservedZones', 'V') IS NOT NULL DROP VIEW fleetops.vw_UnderservedZones;
GO
CREATE VIEW fleetops.vw_UnderservedZones AS
SELECT
    dl.Borough,
    dl.Zone,
    SUM(s.PickupCount)   AS TotalPickups,
    SUM(s.DropoffCount)  AS TotalDropoffs,
    SUM(s.NetImbalance)  AS NetImbalance
FROM fleetops.FactZoneSupplyDemand s
JOIN DimLocation dl ON dl.LocationKey = s.LocationKey
GROUP BY dl.Borough, dl.Zone;
GO

PRINT '=== FLEET/OPERATIONS MART BUILD COMPLETE ===';


--   VALIDATION

-- Trip-count reconciliation (pickup-side table)
SELECT
    (SELECT COUNT(*) FROM FactTaxiTrip)                          AS fact_table_rows,
    (SELECT SUM(TripCount) FROM fleetops.FactZoneHourDemand)     AS mart_trip_count_total,
    CASE WHEN (SELECT COUNT(*) FROM FactTaxiTrip)
            = (SELECT SUM(TripCount) FROM fleetops.FactZoneHourDemand)
         THEN 'MATCH' ELSE 'MISMATCH - investigate' END          AS result;

-- Supply/demand table reconciliation (pickup side and dropoff side, separately)
SELECT
    (SELECT COUNT(*) FROM FactTaxiTrip)                        AS fact_table_rows,
    (SELECT SUM(PickupCount) FROM fleetops.FactZoneSupplyDemand)  AS mart_pickup_total,
    (SELECT SUM(DropoffCount) FROM fleetops.FactZoneSupplyDemand) AS mart_dropoff_total;

-- Sample output
SELECT TOP 10 * FROM fleetops.vw_PeakDemandWindows ORDER BY TotalTrips DESC;
SELECT TOP 10 * FROM fleetops.vw_DemandByZone ORDER BY TotalTrips DESC;
SELECT TOP 10 * FROM fleetops.vw_UnderservedZones ORDER BY NetImbalance ASC;   -- most negative = most underserved
