-- Databricks notebook source
-- =====================================================================
-- MODEL_1_gold_galaxy_schema.sql | the galaxy schema (OLAP layer)
-- Who    : Person 2 (OLAP model)
-- Goal   : 2 fact tables + 5 dimensions + 1 bridge, read by Power BI
-- Before : Person 1 said Silver is ready (28 PASS)
-- Expect : fact_ticket 31,653 | fact_train 19,871 | dim_route 64 | dim_station 31 | dim_slot 576 | dim_date 152
-- =====================================================================

-- COMMAND ----------

USE CATALOG workspace;

-- Grain: one row per ticket (must stay 31,653 after the joins)
CREATE OR REPLACE TABLE railway_gold.fact_ticket AS
SELECT
  t.transaction_id,
  t.journey_date, t.purchase_date, t.purchase_hour, t.booking_lead_days,
  l.route_code, l.slot_key, l.train_key,
  r.departure_station_code, r.arrival_station_code,
  t.departure_hour,
  t.purchase_type, t.payment_method, t.railcard, t.ticket_class, t.ticket_type,
  t.price_gbp,
  t.journey_status, t.delay_reason, t.delay_minutes,
  t.is_on_time, t.is_delayed, t.is_cancelled, t.is_disrupted,
  t.is_refund_requested, t.delayed_under_15_flag,
  c.delay_band, c.scheme_applied, c.scheme_status, c.delay_repay_entitlement,
  c.est_comp_single_min_gbp, c.est_comp_single_max_gbp,
  c.refund_upper_bound_gbp, c.compensation_gap_class
FROM railway_silver.tickets t
JOIN railway_silver.ticket_links l      ON l.transaction_id = t.transaction_id
JOIN railway_silver.routes r            ON r.route_code     = l.route_code
LEFT JOIN railway_silver.ticket_compensation c ON c.transaction_id = t.transaction_id;

-- COMMAND ----------

-- Grain: one row per train run (journey date + route + departure time)
-- Rebuilt here from the tickets, then checked against the enrichment (quality gate)
CREATE OR REPLACE TABLE railway_gold.fact_train AS
SELECT
  l.train_key,
  min(t.journey_date)               AS journey_date,
  min(l.route_code)                 AS route_code,
  min(l.slot_key)                   AS slot_key,
  min(t.departure_hour)             AS departure_hour,
  min(t.journey_status)             AS journey_status,
  count(DISTINCT t.journey_status)  AS status_variants,   -- must be 1
  max(t.is_on_time)                 AS is_on_time,
  max(t.is_delayed)                 AS is_delayed,
  max(t.is_cancelled)               AS is_cancelled,
  max(t.is_disrupted)               AS is_disrupted,
  max(t.delay_minutes)              AS delay_minutes,
  min(t.delay_reason)               AS delay_reason,
  count(DISTINCT t.delay_reason)    AS reason_variants,   -- 1 after cleaning (0 if on time)
  count(*)                          AS tickets,
  sum(t.price_gbp)                  AS revenue_gbp,
  sum(t.is_refund_requested)        AS refund_requests
FROM railway_silver.tickets t
JOIN railway_silver.ticket_links l ON l.transaction_id = t.transaction_id
GROUP BY l.train_key;

-- COMMAND ----------

CREATE OR REPLACE TABLE railway_gold.dim_route AS
SELECT route_code, route_name,
       departure_station_code, arrival_station_code, departure_station, arrival_station,
       scheduled_duration_min, straight_line_distance_km,
       route_classification, station_identity, connection_via,
       main_operator, main_operator_scheme, compensation_scheme_applied, scheme_status,
       timetable_limitation, evidence_reference
FROM railway_silver.routes;

CREATE OR REPLACE TABLE railway_gold.dim_station AS
SELECT station_code, station_name, official_station_name, identity_status, candidate_station_codes,
       region, nation, local_authority, network_rail_region, station_facility_owner,
       latitude, longitude,
       CASE WHEN latitude IS NULL THEN 0 ELSE 1 END AS is_mappable,   -- WAKX / WARX = 0
       orr_entries_exits_2023_24, orr_usage_rank_2023_24
FROM railway_silver.stations;

CREATE OR REPLACE TABLE railway_gold.dim_operator AS
SELECT operator, operator_code, compensation_scheme, scheme_source
FROM railway_silver.operators;

CREATE OR REPLACE TABLE railway_gold.dim_slot AS
SELECT DISTINCT slot_key, route_code, route_name, departure_time_hhmm
FROM railway_silver.ticket_links;

CREATE OR REPLACE TABLE railway_gold.dim_date AS
SELECT * FROM railway_silver.calendar;

CREATE OR REPLACE TABLE railway_gold.bridge_route_operator AS
SELECT route_operator_key, route_code, operator, operator_code,
       timetable_verification, is_main_operator, compensation_scheme
FROM railway_silver.route_operators;

-- COMMAND ----------

-- Quick check: row counts of the model
            SELECT 'fact_ticket' AS table_name, count(*) AS row_count FROM railway_gold.fact_ticket
  UNION ALL SELECT 'fact_train',  count(*) FROM railway_gold.fact_train
  UNION ALL SELECT 'dim_route',   count(*) FROM railway_gold.dim_route
  UNION ALL SELECT 'dim_station', count(*) FROM railway_gold.dim_station
  UNION ALL SELECT 'dim_operator',count(*) FROM railway_gold.dim_operator
  UNION ALL SELECT 'dim_slot',    count(*) FROM railway_gold.dim_slot
  UNION ALL SELECT 'dim_date',    count(*) FROM railway_gold.dim_date
  UNION ALL SELECT 'bridge_route_operator', count(*) FROM railway_gold.bridge_route_operator;
