-- Task 4 - Creating Dimensional Data Warehouse Design

IF DB_ID('NYCTaxi_DW') IS NULL
BEGIN
    CREATE DATABASE NYCTaxi_DW;
END
GO

USE NYCTaxi_DW;
GO

-- DIMENSION TABLES

-- DimDate: used twice in the fact table (role-playing) for pick up and drop off
CREATE TABLE DimDate (
    DateKey         INT             NOT NULL,
    FullDate        DATE            NOT NULL,
    DayOfMonth      SMALLINT        NOT NULL,
    DayName         VARCHAR(10)     NOT NULL,  
    MonthNumber     SMALLINT        NOT NULL,
    MonthName       VARCHAR(10)     NOT NULL,  
    Quarter         SMALLINT        NOT NULL,
    Year            SMALLINT        NOT NULL,
    IsWeekend       BIT             NOT NULL,
    CONSTRAINT PK_DimDate PRIMARY KEY (DateKey)
);

-- DimTime: used twice in the fact table (role-playing) for pick up and drop off
CREATE TABLE DimTime (
    TimeKey         INT             NOT NULL,
    HourOfDay       SMALLINT        NOT NULL,   
    MinuteOfHour    SMALLINT        NOT NULL,   
    TimePeriod      VARCHAR(15)     NOT NULL,   
    IsRushHour      BIT             NOT NULL,
    CONSTRAINT PK_DimTime PRIMARY KEY (TimeKey)
);

-- DimLocation: used twice in the fact table (role-playing) for pick up and drop off
-- Sourced from the TLC Taxi Zone lookup table 
CREATE TABLE DimLocation (
    LocationKey     INT             NOT NULL,
    LocationID      INT             NOT NULL,   
    Borough         VARCHAR(30)     NOT NULL,
    Zone            VARCHAR(60)     NOT NULL,
    ServiceZone     VARCHAR(30)     NULL,
    CONSTRAINT PK_DimLocation PRIMARY KEY (LocationKey)
);

-- DimVendor: sourced from the constructed JSON reference file.
CREATE TABLE DimVendor (
    VendorKey       INT             NOT NULL,
    VendorID        INT             NOT NULL,   
    VendorName      VARCHAR(60)     NOT NULL,
    CONSTRAINT PK_DimVendor PRIMARY KEY (VendorKey)
);

-- DimRateCode: sourced from the constructed JSON reference file.
CREATE TABLE DimRateCode (
    RateCodeKey     INT             NOT NULL,
    RateCodeID      INT             NOT NULL,   
    RateDescription VARCHAR(40)     NOT NULL,
    CONSTRAINT PK_DimRateCode PRIMARY KEY (RateCodeKey)
);

-- DimPaymentType: derived from the TLC data dictionary payment_type codes.
CREATE TABLE DimPaymentType (
    PaymentTypeKey      INT             NOT NULL,
    PaymentTypeID        INT             NOT NULL,  
    PaymentDescription   VARCHAR(30)     NOT NULL,   -- e.g. Credit card, Cash
    CONSTRAINT PK_DimPaymentType PRIMARY KEY (PaymentTypeKey)
);

-- FACT TABLE

CREATE TABLE FactTaxiTrip (
    TripKey                 BIGINT          NOT NULL,   
    PickupDateKey            INT             NOT NULL,
    DropoffDateKey           INT             NOT NULL,
    PickupTimeKey            INT             NOT NULL,
    DropoffTimeKey           INT             NOT NULL,
    PickupLocationKey        INT             NOT NULL,
    DropoffLocationKey       INT             NOT NULL,
    VendorKey                INT             NOT NULL,
    RateCodeKey              INT             NOT NULL,
    PaymentTypeKey           INT             NOT NULL,

    -- Measures
    PassengerCount            SMALLINT        NULL,
    TripDistance               DECIMAL(8,2)    NOT NULL,
    FareAmount                 DECIMAL(10,2)   NOT NULL,
    ExtraCharges                DECIMAL(10,2)   NOT NULL DEFAULT 0,
    MtaTax                      DECIMAL(10,2)   NOT NULL DEFAULT 0,
    TipAmount                   DECIMAL(10,2)   NOT NULL DEFAULT 0,
    TollsAmount                 DECIMAL(10,2)   NOT NULL DEFAULT 0,
    ImprovementSurcharge        DECIMAL(10,2)   NOT NULL DEFAULT 0,
    TotalAmount                 DECIMAL(10,2)   NOT NULL,
    TripDurationMinutes         INT             NOT NULL,

    CONSTRAINT PK_FactTaxiTrip PRIMARY KEY (TripKey),

    -- Role-playing Date dimension
    CONSTRAINT FK_Fact_PickupDate   FOREIGN KEY (PickupDateKey)   REFERENCES DimDate (DateKey),
    CONSTRAINT FK_Fact_DropoffDate  FOREIGN KEY (DropoffDateKey)  REFERENCES DimDate (DateKey),

    -- Role-playing Time dimension
    CONSTRAINT FK_Fact_PickupTime   FOREIGN KEY (PickupTimeKey)   REFERENCES DimTime (TimeKey),
    CONSTRAINT FK_Fact_DropoffTime  FOREIGN KEY (DropoffTimeKey)  REFERENCES DimTime (TimeKey),

    -- Role-playing Location dimension
    CONSTRAINT FK_Fact_PickupLoc    FOREIGN KEY (PickupLocationKey)  REFERENCES DimLocation (LocationKey),
    CONSTRAINT FK_Fact_DropoffLoc   FOREIGN KEY (DropoffLocationKey) REFERENCES DimLocation (LocationKey),

    -- Standard dimensions
    CONSTRAINT FK_Fact_Vendor       FOREIGN KEY (VendorKey)       REFERENCES DimVendor (VendorKey),
    CONSTRAINT FK_Fact_RateCode     FOREIGN KEY (RateCodeKey)     REFERENCES DimRateCode (RateCodeKey),
    CONSTRAINT FK_Fact_PaymentType  FOREIGN KEY (PaymentTypeKey)  REFERENCES DimPaymentType (PaymentTypeKey)
);

-- INDEXES

CREATE INDEX IX_Fact_PickupDate  ON FactTaxiTrip (PickupDateKey);
CREATE INDEX IX_Fact_PickupLoc   ON FactTaxiTrip (PickupLocationKey);
CREATE INDEX IX_Fact_DropoffLoc  ON FactTaxiTrip (DropoffLocationKey);
CREATE INDEX IX_Fact_Vendor      ON FactTaxiTrip (VendorKey);
GO


PRINT '=== DW SCHEMA CREATED ===';
SELECT TABLE_NAME, COUNT(*) AS column_count
FROM INFORMATION_SCHEMA.COLUMNS
WHERE TABLE_SCHEMA = 'dbo'
GROUP BY TABLE_NAME
ORDER BY TABLE_NAME;
