-- OnTime as a star (schema/OnTime.xml): small dimension tables built from ontime, and an
-- ontime_fact table carrying every key and name the cube's members are made of, so the server
-- reads members from tables of a few hundred rows and answers cells and filters from
-- ontime_fact without joins (AttributeMapping, engine 9.3.0-emondrian.113+).
-- Run by init-ontime.sh after a load; ontime_fact is then filled one year at a time by
-- ontime-star-fact.sql, which keeps each query small on a server with little memory.
-- Source: DaxForPowerBI ontime/star.sql.

DROP TABLE IF EXISTS default.ontime_dim_airline;
CREATE TABLE default.ontime_dim_airline
ENGINE = MergeTree ORDER BY Reporting_Airline AS
SELECT DISTINCT Reporting_Airline
FROM default.ontime;

DROP TABLE IF EXISTS default.ontime_dim_time;
CREATE TABLE default.ontime_dim_time
ENGINE = MergeTree ORDER BY YearMonth AS
SELECT
  toUInt32(Year * 100 + Month) AS YearMonth,
  Year,
  Quarter,
  Month,
  concat('Q', toString(Quarter)) AS QuarterName,
  CASE Month
    WHEN 1  THEN 'January'    WHEN 2  THEN 'February'  WHEN 3  THEN 'March'
    WHEN 4  THEN 'April'      WHEN 5  THEN 'May'       WHEN 6  THEN 'June'
    WHEN 7  THEN 'July'       WHEN 8  THEN 'August'    WHEN 9  THEN 'September'
    WHEN 10 THEN 'October'    WHEN 11 THEN 'November'  WHEN 12 THEN 'December'
  END AS MonthName
FROM default.ontime
GROUP BY Year, Quarter, Month;

DROP TABLE IF EXISTS default.ontime_dim_day_of_week;
CREATE TABLE default.ontime_dim_day_of_week
ENGINE = MergeTree ORDER BY DayOfWeekKey AS
SELECT
  DayOfWeek AS DayOfWeekKey,
  CASE DayOfWeek
    WHEN 1 THEN 'Monday'    WHEN 2 THEN 'Tuesday'  WHEN 3 THEN 'Wednesday'
    WHEN 4 THEN 'Thursday'  WHEN 5 THEN 'Friday'   WHEN 6 THEN 'Saturday'
    WHEN 7 THEN 'Sunday'
  END AS DayOfWeekName
FROM default.ontime
GROUP BY DayOfWeek;

-- One row per airport code. A few codes (SJU, STT, STX, GUM, USA, SPN on the full data)
-- appear with two city/state spellings over the years; the most frequent spelling wins.
-- The old view kept both, so the fact->dimension join counted those airports' flights twice.
DROP TABLE IF EXISTS default.ontime_dim_origin_airport;
CREATE TABLE default.ontime_dim_origin_airport
ENGINE = MergeTree ORDER BY AirportCode AS
SELECT
  AirportCode,
  tupleElement(argMax((c, s), n), 1) AS CityName,
  tupleElement(argMax((c, s), n), 2) AS StateName
FROM
(
  SELECT toString(Origin) AS AirportCode, toString(OriginCityName) AS c,
         toString(OriginStateName) AS s, count() AS n
  FROM default.ontime
  GROUP BY AirportCode, c, s
)
GROUP BY AirportCode;

DROP TABLE IF EXISTS default.ontime_dim_dest_airport;
CREATE TABLE default.ontime_dim_dest_airport
ENGINE = MergeTree ORDER BY AirportCode AS
SELECT
  AirportCode,
  tupleElement(argMax((c, s), n), 1) AS CityName,
  tupleElement(argMax((c, s), n), 2) AS StateName
FROM
(
  SELECT toString(Dest) AS AirportCode, toString(DestCityName) AS c,
         toString(DestStateName) AS s, count() AS n
  FROM default.ontime
  GROUP BY AirportCode, c, s
)
GROUP BY AirportCode;

DROP TABLE IF EXISTS default.ontime_dim_distance_group;
CREATE TABLE default.ontime_dim_distance_group
ENGINE = MergeTree ORDER BY DistanceGroupKey AS
SELECT
  toUInt8(DistanceGroup) AS DistanceGroupKey,
  CASE toUInt8(DistanceGroup)
    WHEN 1  THEN 'Less than 250 mi'  WHEN 2  THEN '250-499 mi'
    WHEN 3  THEN '500-749 mi'        WHEN 4  THEN '750-999 mi'
    WHEN 5  THEN '1000-1249 mi'      WHEN 6  THEN '1250-1499 mi'
    WHEN 7  THEN '1500-1749 mi'      WHEN 8  THEN '1750-1999 mi'
    WHEN 9  THEN '2000-2249 mi'      WHEN 10 THEN '2250-2499 mi'
    WHEN 11 THEN '2500 mi and more'
  END AS DistanceGroupName
FROM default.ontime
GROUP BY DistanceGroupKey;

-- Only tail numbers that are safe as MDX member names; the others stay out of the
-- dimension, as they did in the old view, and get NULL in the fact's TailKey.
DROP TABLE IF EXISTS default.ontime_dim_tail;
CREATE TABLE default.ontime_dim_tail
ENGINE = MergeTree ORDER BY Tail_Number AS
SELECT DISTINCT toString(Tail_Number) AS Tail_Number
FROM default.ontime
WHERE match(Tail_Number, '^[A-Za-z0-9@\\-/#?]*$');

-- The fact table, empty: ontime-star-fact.sql fills it one year at a time. Its city, state and
-- name columns come from the dimension tables above, not from the row, so a query on the fact
-- table gets exactly what a join to the dimension would.
DROP TABLE IF EXISTS default.ontime_fact;
CREATE TABLE default.ontime_fact
ENGINE = MergeTree ORDER BY (Year, Month, Reporting_Airline, OriginCode) AS
SELECT
  toUInt32(o.Year * 100 + o.Month)       AS YearMonth,
  o.Year                                 AS Year,
  o.Quarter                              AS Quarter,
  o.Month                                AS Month,
  toLowCardinality(t.QuarterName)        AS QuarterName,
  toLowCardinality(t.MonthName)          AS MonthName,
  o.DayOfWeek                            AS DayOfWeek,
  toLowCardinality(w.DayOfWeekName)      AS DayOfWeekName,
  o.Reporting_Airline                    AS Reporting_Airline,
  toString(o.Origin)                     AS OriginCode,
  toLowCardinality(oa.CityName)          AS OriginCityName,
  toLowCardinality(oa.StateName)         AS OriginStateName,
  toString(o.Dest)                       AS DestCode,
  toLowCardinality(da.CityName)          AS DestCityName,
  toLowCardinality(da.StateName)         AS DestStateName,
  toUInt8(o.DistanceGroup)               AS DistanceGroupKey,
  toLowCardinality(g.DistanceGroupName)  AS DistanceGroupName,
  o.Tail_Number                          AS Tail_Number,
  if(match(o.Tail_Number, '^[A-Za-z0-9@\\-/#?]*$'),
     toNullable(toString(o.Tail_Number)), NULL) AS TailKey,
  o.Flights                              AS Flights,
  o.DepDelayMinutes                      AS DepDelayMinutes,
  o.ArrDelayMinutes                      AS ArrDelayMinutes,
  o.ArrDel15                             AS ArrDel15,
  o.Cancelled                            AS Cancelled,
  o.Diverted                             AS Diverted
FROM default.ontime AS o
LEFT JOIN default.ontime_dim_origin_airport AS oa ON oa.AirportCode = toString(o.Origin)
LEFT JOIN default.ontime_dim_dest_airport   AS da ON da.AirportCode = toString(o.Dest)
LEFT JOIN default.ontime_dim_time           AS t  ON t.YearMonth = toUInt32(o.Year * 100 + o.Month)
LEFT JOIN default.ontime_dim_day_of_week    AS w  ON w.DayOfWeekKey = o.DayOfWeek
LEFT JOIN default.ontime_dim_distance_group AS g  ON g.DistanceGroupKey = toUInt8(o.DistanceGroup)
LIMIT 0;

-- Aggregate projections: the cube's queries by month and airline (and origin airport) read a few
-- thousand pre-summed rows instead of the whole fact table; ClickHouse picks them by itself and the
-- answers are the same (2026-12-18: full-volume MDX p50 533 -> 18 ms). A rebuild that drops the
-- table drops them, so they are created here with it. Added to the empty table, they are filled by every INSERT.
ALTER TABLE default.ontime_fact ADD PROJECTION IF NOT EXISTS p_month_airline (
  SELECT Year, Quarter, QuarterName, Month, MonthName, Reporting_Airline,
         sum(Flights) AS Flights, sum(Cancelled) AS Cancelled, sum(Diverted) AS Diverted, sum(ArrDel15) AS ArrDel15,
         sum(ArrDelayMinutes) AS ArrDelayMinutes, sum(DepDelayMinutes) AS DepDelayMinutes, count() AS n
  GROUP BY Year, Quarter, QuarterName, Month, MonthName, Reporting_Airline);
ALTER TABLE default.ontime_fact ADD PROJECTION IF NOT EXISTS p_month_airline_origin (
  SELECT Year, Quarter, QuarterName, Month, MonthName, Reporting_Airline, OriginStateName, OriginCityName, OriginCode,
         sum(Flights) AS Flights, sum(Cancelled) AS Cancelled, sum(Diverted) AS Diverted, sum(ArrDel15) AS ArrDel15,
         sum(ArrDelayMinutes) AS ArrDelayMinutes, sum(DepDelayMinutes) AS DepDelayMinutes, count() AS n
  GROUP BY Year, Quarter, QuarterName, Month, MonthName, Reporting_Airline, OriginStateName, OriginCityName, OriginCode);
