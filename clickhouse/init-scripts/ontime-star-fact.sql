-- One year of ontime_fact (see ontime-star.sql); init-ontime.sh runs it once per year in
-- ontime with --param_year=<year>.
INSERT INTO default.ontime_fact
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
FROM (SELECT * FROM default.ontime WHERE Year = {year:UInt16}) AS o
LEFT JOIN default.ontime_dim_origin_airport AS oa ON oa.AirportCode = toString(o.Origin)
LEFT JOIN default.ontime_dim_dest_airport   AS da ON da.AirportCode = toString(o.Dest)
LEFT JOIN default.ontime_dim_time           AS t  ON t.YearMonth = toUInt32(o.Year * 100 + o.Month)
LEFT JOIN default.ontime_dim_day_of_week    AS w  ON w.DayOfWeekKey = o.DayOfWeek
LEFT JOIN default.ontime_dim_distance_group AS g  ON g.DistanceGroupKey = toUInt8(o.DistanceGroup)
SETTINGS max_threads = 4, max_block_size = 65536, max_insert_threads = 1;
