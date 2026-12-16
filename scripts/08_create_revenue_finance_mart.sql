--   08_create_revenue_finance_mart.sql
--   Task 6: Data Mart Development
  

USE NYCTaxi_DW;
GO

PRINT '=== REVENUE/FINANCE MART BUILD START ===';

IF NOT EXISTS (SELECT 1 FROM sys.schemas WHERE name = 'finance')
    EXEC('CREATE SCHEMA finance');
GO

--   TABLE: finance.FactRevenueSummary
 
IF OBJECT_ID('finance.FactRevenueSummary', 'U') IS NOT NULL DROP TABLE finance.FactRevenueSummary;

CREATE TABLE finance.FactRevenueSummary (
    SummaryKey          INT             NOT NULL IDENTITY(1,1),
    DateKey               INT             NOT NULL,
    PaymentTypeKey          INT             NOT NULL,
    RateCodeKey               INT             NOT NULL,

    TripCount                   INT             NOT NULL,
    TotalFareAmount                DECIMAL(14,2)   NOT NULL,
    TotalTipAmount                    DECIMAL(14,2)   NOT NULL,
    TotalTollsAmount                     DECIMAL(14,2)   NOT NULL,
    TotalAmount                             DECIMAL(14,2)   NOT NULL,
    AvgFareAmount                              DECIMAL(10,2)   NOT NULL,
    AvgTipAmount                                  DECIMAL(10,2)   NOT NULL,
    AvgTipPercentage                                 DECIMAL(6,2)    NOT NULL,   -- tip as % of fare

    CONSTRAINT PK_FactRevenueSummary PRIMARY KEY (SummaryKey),
    CONSTRAINT FK_Rev_Date        FOREIGN KEY (DateKey)        REFERENCES DimDate (DateKey),
    CONSTRAINT FK_Rev_PaymentType FOREIGN KEY (PaymentTypeKey) REFERENCES DimPaymentType (PaymentTypeKey),
    CONSTRAINT FK_Rev_RateCode    FOREIGN KEY (RateCodeKey)    REFERENCES DimRateCode (RateCodeKey)
);
GO

INSERT INTO finance.FactRevenueSummary (
    DateKey, PaymentTypeKey, RateCodeKey,
    TripCount, TotalFareAmount, TotalTipAmount, TotalTollsAmount, TotalAmount,
    AvgFareAmount, AvgTipAmount, AvgTipPercentage
)
SELECT
    f.PickupDateKey                                      AS DateKey,
    f.PaymentTypeKey,
    f.RateCodeKey,

    COUNT(*)                                              AS TripCount,
    SUM(f.FareAmount)                                     AS TotalFareAmount,
    SUM(f.TipAmount)                                      AS TotalTipAmount,
    SUM(f.TollsAmount)                                    AS TotalTollsAmount,
    SUM(f.TotalAmount)                                    AS TotalAmount,
    CAST(AVG(f.FareAmount) AS DECIMAL(10,2))              AS AvgFareAmount,
    CAST(AVG(f.TipAmount) AS DECIMAL(10,2))               AS AvgTipAmount,
    CAST(
        SUM(f.TipAmount) * 100.0 / NULLIF(SUM(f.FareAmount), 0)
        AS DECIMAL(6,2)
    )                                                      AS AvgTipPercentage

FROM FactTaxiTrip f
GROUP BY f.PickupDateKey, f.PaymentTypeKey, f.RateCodeKey;

DECLARE @RevRows INT = (SELECT COUNT(*) FROM finance.FactRevenueSummary);
PRINT CONCAT('finance.FactRevenueSummary rows: ', @RevRows);

CREATE INDEX IX_Rev_Date        ON finance.FactRevenueSummary (DateKey);
CREATE INDEX IX_Rev_PaymentType ON finance.FactRevenueSummary (PaymentTypeKey);
CREATE INDEX IX_Rev_RateCode    ON finance.FactRevenueSummary (RateCodeKey);
GO

--   REPORTING VIEWS
  

-- Revenue by rate code (answers: do airport/flat-rate trips drive more revenue?)
IF OBJECT_ID('finance.vw_RevenueByRateCode', 'V') IS NOT NULL DROP VIEW finance.vw_RevenueByRateCode;
GO
CREATE VIEW finance.vw_RevenueByRateCode AS
SELECT
    rc.RateDescription,
    SUM(r.TripCount)                                    AS TotalTrips,
    SUM(r.TotalAmount)                                  AS TotalRevenue,
    CAST(AVG(r.AvgFareAmount) AS DECIMAL(10,2))        AS AvgFareAmount,
    CAST(SUM(r.TotalAmount) / NULLIF(SUM(r.TripCount), 0) AS DECIMAL(10,2)) AS RevenuePerTrip
FROM finance.FactRevenueSummary r
JOIN DimRateCode rc ON rc.RateCodeKey = r.RateCodeKey
GROUP BY rc.RateDescription;
GO

-- Revenue by payment type
IF OBJECT_ID('finance.vw_RevenueByPaymentType', 'V') IS NOT NULL DROP VIEW finance.vw_RevenueByPaymentType;
GO
CREATE VIEW finance.vw_RevenueByPaymentType AS
SELECT
    pt.PaymentDescription,
    SUM(r.TripCount)                                    AS TotalTrips,
    SUM(r.TotalAmount)                                  AS TotalRevenue,
    SUM(r.TotalTipAmount)                               AS TotalTips,
    CAST(AVG(r.AvgTipPercentage) AS DECIMAL(6,2))      AS AvgTipPercentage
FROM finance.FactRevenueSummary r
JOIN DimPaymentType pt ON pt.PaymentTypeKey = r.PaymentTypeKey
GROUP BY pt.PaymentDescription;
GO

-- Daily revenue trend (time-based line chart)
IF OBJECT_ID('finance.vw_DailyRevenueTrend', 'V') IS NOT NULL DROP VIEW finance.vw_DailyRevenueTrend;
GO
CREATE VIEW finance.vw_DailyRevenueTrend AS
SELECT
    d.FullDate,
    SUM(r.TripCount)                                    AS TripCount,
    SUM(r.TotalAmount)                                  AS TotalRevenue,
    SUM(r.TotalTipAmount)                               AS TotalTips,
    CAST(AVG(r.AvgTipPercentage) AS DECIMAL(6,2))      AS AvgTipPercentage
FROM finance.FactRevenueSummary r
JOIN DimDate d ON d.DateKey = r.DateKey
GROUP BY d.FullDate;
GO

-- Tipping behaviour: how tip % varies by day of week
IF OBJECT_ID('finance.vw_TippingByDayOfWeek', 'V') IS NOT NULL DROP VIEW finance.vw_TippingByDayOfWeek;
GO
CREATE VIEW finance.vw_TippingByDayOfWeek AS
SELECT
    d.DayName,
    d.IsWeekend,
    SUM(r.TripCount)                                    AS TripCount,
    CAST(SUM(r.TotalTipAmount) * 100.0 / NULLIF(SUM(r.TotalFareAmount), 0) AS DECIMAL(6,2)) AS AvgTipPercentage
FROM finance.FactRevenueSummary r
JOIN DimDate d ON d.DateKey = r.DateKey
GROUP BY d.DayName, d.IsWeekend;
GO

PRINT '=== REVENUE/FINANCE MART BUILD COMPLETE ===';


--   VALIDATION

-- Trip count reconciliation
SELECT
    (SELECT COUNT(*) FROM FactTaxiTrip)                            AS fact_table_rows,
    (SELECT SUM(TripCount) FROM finance.FactRevenueSummary)        AS mart_trip_count_total,
    CASE WHEN (SELECT COUNT(*) FROM FactTaxiTrip)
            = (SELECT SUM(TripCount) FROM finance.FactRevenueSummary)
         THEN 'MATCH' ELSE 'MISMATCH - investigate' END             AS result;

-- Revenue reconciliation
SELECT
    (SELECT SUM(TotalAmount) FROM FactTaxiTrip)                    AS fact_table_revenue,
    (SELECT SUM(TotalAmount) FROM finance.FactRevenueSummary)      AS mart_revenue_total,
    (SELECT SUM(TotalAmount) FROM FactTaxiTrip)
        - (SELECT SUM(TotalAmount) FROM finance.FactRevenueSummary) AS difference;

-- Sample output
SELECT * FROM finance.vw_RevenueByRateCode ORDER BY TotalRevenue DESC;
SELECT * FROM finance.vw_RevenueByPaymentType ORDER BY TotalRevenue DESC;
SELECT TOP 10 * FROM finance.vw_DailyRevenueTrend ORDER BY FullDate;
SELECT * FROM finance.vw_TippingByDayOfWeek ORDER BY AvgTipPercentage DESC;
