-- Databricks notebook source
-- =====================================================================
-- ELT_3_silver.sql | types, fixes and derived columns
-- Who    : Person 1 (ELT)
-- Goal   : Silver tables with clean names (snake_case), real types and the business logic written once
-- Before : ELT_2 ran with CHECK 1 all OK
-- Expect : every CREATE runs without error; the last cell shows 10 tickets
-- =====================================================================

-- COMMAND ----------

USE CATALOG workspace;

-- COMMAND ----------

-- ---------------------------------------------------------------------
-- 2.1 tickets: one row per ticket (31,653)
-- ---------------------------------------------------------------------
CREATE OR REPLACE TABLE railway_silver.tickets AS
WITH typed AS (
  SELECT
    trim(`Transaction ID`)                  AS transaction_id,
    try_cast(`Date of Purchase` AS DATE)    AS purchase_date,
    trim(`Time of Purchase`)                AS purchase_time,
    trim(`Purchase Type`)                   AS purchase_type,
    trim(`Payment Method`)                  AS payment_method,
    trim(`Railcard`)                        AS railcard,          -- 'None' is a real value, not NULL
    trim(`Ticket Class`)                    AS ticket_class,
    trim(`Ticket Type`)                     AS ticket_type,
    try_cast(`Price` AS DECIMAL(10,2))      AS price_gbp,
    trim(`Departure Station`)               AS departure_station_raw,
    trim(`Arrival Destination`)             AS arrival_station_raw,
    try_cast(`Date of Journey` AS DATE)     AS journey_date,
    trim(`Departure Time`)                  AS departure_time,
    trim(`Arrival Time`)                    AS arrival_time,
    nullif(trim(`Actual Arrival Time`), '') AS actual_arrival_time,  -- blank = cancelled
    trim(`Journey Status`)                  AS journey_status,
    nullif(trim(`Reason for Delay`), '')    AS delay_reason,         -- blank = on time
    trim(`Refund Request`)                  AS refund_request
  FROM railway_bronze.tickets
),
timed AS (
  SELECT *,
    try_to_timestamp(CAST(purchase_date AS STRING) || ' ' || purchase_time)      AS purchase_ts,
    try_to_timestamp(CAST(journey_date AS STRING) || ' ' || departure_time)      AS sched_departure_ts,
    try_to_timestamp(CAST(journey_date AS STRING) || ' ' || arrival_time)        AS arrival_same_day_ts,
    try_to_timestamp(CAST(journey_date AS STRING) || ' ' || actual_arrival_time) AS actual_same_day_ts
  FROM typed
),
fixed AS (
  -- A time earlier than the departure time means the train arrived after midnight
  SELECT *,
    CASE WHEN arrival_time < departure_time
         THEN arrival_same_day_ts + INTERVAL 1 DAY ELSE arrival_same_day_ts END AS sched_arrival_ts,
    CASE WHEN actual_arrival_time < departure_time
         THEN actual_same_day_ts + INTERVAL 1 DAY ELSE actual_same_day_ts END   AS actual_arrival_ts,
    CASE WHEN arrival_time < departure_time THEN 1 ELSE 0 END                   AS overnight_arrival_flag
  FROM timed
)
SELECT
  transaction_id,
  purchase_date, purchase_ts, hour(purchase_ts) AS purchase_hour,
  purchase_type, payment_method, railcard, ticket_class, ticket_type, price_gbp,
  departure_station_raw, arrival_station_raw,
  journey_date, sched_departure_ts, sched_arrival_ts, actual_arrival_ts,
  hour(sched_departure_ts) AS departure_hour,
  overnight_arrival_flag,
  journey_status, delay_reason, refund_request,
  CASE WHEN journey_status = 'Cancelled' THEN NULL
       ELSE timestampdiff(MINUTE, sched_arrival_ts, actual_arrival_ts) END AS delay_minutes,
  datediff(journey_date, purchase_date)                                    AS booking_lead_days,
  CASE WHEN journey_status = 'On Time'   THEN 1 ELSE 0 END AS is_on_time,
  CASE WHEN journey_status = 'Delayed'   THEN 1 ELSE 0 END AS is_delayed,
  CASE WHEN journey_status = 'Cancelled' THEN 1 ELSE 0 END AS is_cancelled,
  CASE WHEN journey_status <> 'On Time'  THEN 1 ELSE 0 END AS is_disrupted,
  CASE WHEN upper(refund_request) IN ('YES', 'TRUE', '1') THEN 1 ELSE 0 END AS is_refund_requested,
  CASE WHEN journey_status = 'Delayed'
        AND timestampdiff(MINUTE, sched_arrival_ts, actual_arrival_ts) < 15
       THEN 1 ELSE 0 END                                   AS delayed_under_15_flag,
  current_timestamp()                                      AS _silver_built_at
FROM fixed;

-- COMMAND ----------

-- ---------------------------------------------------------------------
-- 2.2 ticket_links: keys from the approved enrichment (+ reference values)
-- ---------------------------------------------------------------------
CREATE OR REPLACE TABLE railway_silver.ticket_links AS
SELECT
  trim(`Transaction ID`)                    AS transaction_id,
  trim(`Departure Station (Standard)`)      AS departure_station,
  trim(`Arrival Station (Standard)`)        AS arrival_station,
  trim(`Route Name`)                        AS route_name,
  trim(`Route Code`)                        AS route_code,
  trim(`Departure Time (HH:MM)`)            AS departure_time_hhmm,
  trim(`Slot Key`)                          AS slot_key,
  trim(`Train Key`)                         AS train_key,
  CAST(try_cast(`Overnight Arrival Flag` AS BOOLEAN) AS INT) AS overnight_arrival_flag_ref,
  try_cast(`Delay (min)` AS INT)            AS delay_minutes_ref,
  try_cast(`Booking Lead (days)` AS INT)    AS booking_lead_days_ref
FROM railway_bronze.ticket_links;

-- COMMAND ----------

-- ---------------------------------------------------------------------
-- 2.3 ticket_compensation: estimates from the approved enrichment (GBP)
-- ---------------------------------------------------------------------
CREATE OR REPLACE TABLE railway_silver.ticket_compensation AS
SELECT
  trim(`Transaction ID`)                                          AS transaction_id,
  trim(`Route Code`)                                              AS route_code,
  trim(`Route Classification`)                                    AS route_classification,
  nullif(trim(`Main Operator`), '')                               AS main_operator,
  trim(`Scheme Applied`)                                          AS scheme_applied,
  trim(`Scheme Status`)                                           AS scheme_status,
  trim(`Journey Status`)                                          AS journey_status,
  try_cast(`Delay (min)` AS INT)                                  AS delay_minutes,
  trim(`Delay Band`)                                              AS delay_band,
  trim(`Delay Repay Entitlement`)                                 AS delay_repay_entitlement,
  try_cast(`Est Compensation Single Min (GBP)` AS DECIMAL(10,2))  AS est_comp_single_min_gbp,
  try_cast(`Est Compensation Single Max (GBP)` AS DECIMAL(10,2))  AS est_comp_single_max_gbp,
  try_cast(`Est Compensation Return Min (GBP)` AS DECIMAL(10,2))  AS est_comp_return_min_gbp,
  try_cast(`Est Compensation Return Max (GBP)` AS DECIMAL(10,2))  AS est_comp_return_max_gbp,
  try_cast(`Refund Upper Bound if Not Travelled (GBP)` AS DECIMAL(10,2)) AS refund_upper_bound_gbp,
  CAST(try_cast(`Refund Requested` AS BOOLEAN) AS INT)           AS refund_requested_flag,
  trim(`Compensation Gap Class`)                                  AS compensation_gap_class
FROM railway_bronze.ticket_compensation;

-- COMMAND ----------

-- ---------------------------------------------------------------------
-- 2.4 trains_ref: the enrichment's train table, kept ONLY to validate
--     the train table we rebuild ourselves in Gold
-- ---------------------------------------------------------------------
CREATE OR REPLACE TABLE railway_silver.trains_ref AS
SELECT
  trim(`Train Key`)                    AS train_key,
  trim(`Route Code`)                   AS route_code,
  trim(`Journey Status`)               AS journey_status,
  try_cast(`Delay (min)` AS INT)       AS delay_minutes,
  try_cast(`Tickets` AS INT)           AS tickets,
  try_cast(`Revenue` AS DECIMAL(12,2)) AS revenue_gbp
FROM railway_bronze.trains;

CREATE OR REPLACE TABLE railway_silver.timetable_slots_ref AS
SELECT
  trim(`Slot Key`)                      AS slot_key,
  trim(`Route Name`)                    AS route_name,
  trim(`Departure Time (HH:MM)`)        AS departure_time_hhmm,
  try_cast(`Runs` AS INT)               AS runs,
  try_cast(`Disrupted Runs` AS INT)     AS disrupted_runs,
  CAST(try_cast(`Chronic Slot Flag` AS BOOLEAN) AS INT) AS chronic_slot_flag
FROM railway_bronze.timetable_slots;

-- COMMAND ----------

-- ---------------------------------------------------------------------
-- 2.5 reference tables (dimensions)
-- ---------------------------------------------------------------------
CREATE OR REPLACE TABLE railway_silver.routes AS
SELECT
  trim(`Route Code`)                                 AS route_code,
  trim(`Route Name`)                                 AS route_name,
  trim(`Departure Station Code`)                     AS departure_station_code,
  trim(`Arrival Station Code`)                       AS arrival_station_code,
  trim(`Departure Station`)                          AS departure_station,
  trim(`Arrival Station`)                            AS arrival_station,
  try_cast(`Scheduled Duration (min)` AS INT)        AS scheduled_duration_min,
  try_cast(`Straight-Line Distance (km)` AS DOUBLE)  AS straight_line_distance_km,  -- not rail distance
  trim(`Route Classification`)                       AS route_classification,
  trim(`Station Identity`)                           AS station_identity,
  trim(`Evidence Reference (NRT Dec 2023)`)          AS evidence_reference,
  nullif(trim(`Connection Via`), '')                 AS connection_via,
  nullif(trim(`Main Operator`), '')                  AS main_operator,
  nullif(trim(`Main Operator Scheme`), '')           AS main_operator_scheme,
  trim(`Compensation Scheme Applied`)                AS compensation_scheme_applied,
  trim(`Scheme Status`)                              AS scheme_status,
  nullif(trim(`Timetable Limitation`), '')           AS timetable_limitation,
  try_cast(`Trains` AS INT)                          AS trains_ref,
  try_cast(`Disrupted Trains` AS INT)                AS disrupted_trains_ref
FROM railway_bronze.routes;

CREATE OR REPLACE TABLE railway_silver.route_operators AS
SELECT
  trim(`Route Operator Key`)                  AS route_operator_key,
  trim(`Route Code`)                          AS route_code,
  trim(`Operator`)                            AS operator,
  trim(`Operator Code`)                       AS operator_code,
  trim(`Dec 2023 Timetable Verification`)     AS timetable_verification,  -- Confirmed / Not Confirmed
  nullif(trim(`Verification Evidence`), '')   AS verification_evidence,
  CAST(try_cast(`Is Main Operator` AS BOOLEAN) AS INT) AS is_main_operator,
  trim(`Compensation Scheme`)                 AS compensation_scheme
FROM railway_bronze.route_operators;

CREATE OR REPLACE TABLE railway_silver.operators AS
SELECT
  trim(`Operator`)                  AS operator,
  trim(`NRT Operator Code`)         AS operator_code,
  trim(`Compensation Scheme`)       AS compensation_scheme,
  trim(`Scheme Source`)             AS scheme_source
FROM railway_bronze.operators;

CREATE OR REPLACE TABLE railway_silver.stations AS
SELECT
  trim(`Station Code`)                              AS station_code,
  trim(`Station Name`)                              AS station_name,
  nullif(trim(`Official Station Name`), '')         AS official_station_name,
  trim(`Identity Status`)                           AS identity_status,
  nullif(trim(`Candidate Station Codes`), '')       AS candidate_station_codes,
  nullif(trim(`Region`), '')                        AS region,
  nullif(trim(`Nation`), '')                        AS nation,
  nullif(trim(`Local Authority`), '')               AS local_authority,
  nullif(trim(`Network Rail Region`), '')           AS network_rail_region,
  nullif(trim(`Station Facility Owner 2023-24`), '') AS station_facility_owner,
  try_cast(`Latitude` AS DOUBLE)                    AS latitude,
  try_cast(`Longitude` AS DOUBLE)                   AS longitude,
  try_cast(`ORR Entries and Exits 2023-24` AS BIGINT) AS orr_entries_exits_2023_24,
  try_cast(`ORR Usage Rank 2023-24` AS INT)         AS orr_usage_rank_2023_24
FROM railway_bronze.stations;

CREATE OR REPLACE TABLE railway_silver.station_map AS
SELECT
  trim(`Raw Station Name`)                      AS raw_station_name,
  trim(`Station Code`)                          AS station_code,
  trim(`Station Name`)                          AS station_name,
  trim(`Mapping Rule`)                          AS mapping_rule,
  trim(`Identity Status`)                       AS identity_status,
  nullif(trim(`Candidate Station Codes`), '')   AS candidate_station_codes
FROM railway_bronze.station_map;

CREATE OR REPLACE TABLE railway_silver.calendar AS
SELECT
  try_cast(`Date` AS DATE)                  AS calendar_date,
  try_cast(`Year` AS INT)                   AS year,
  trim(`Quarter`)                           AS quarter,
  try_cast(`Month Number` AS INT)           AS month_number,
  trim(`Month Name`)                        AS month_name,
  trim(`Year Month`)                        AS year_month,
  try_cast(`Week Start (Monday)` AS DATE)   AS week_start,
  try_cast(`ISO Week` AS INT)               AS iso_week,
  try_cast(`Day of Week Number` AS INT)     AS day_of_week_number,  -- 1 = Monday
  trim(`Day Name`)                          AS day_name,
  CAST(try_cast(`Is Weekend` AS BOOLEAN) AS INT) AS is_weekend
FROM railway_bronze.calendar;

-- COMMAND ----------

-- Quick look: 10 tickets with the new columns (delay_minutes, booking_lead_days, flags...)
SELECT * FROM railway_silver.tickets LIMIT 10;
