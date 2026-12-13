-- Databricks notebook source
-- =====================================================================
-- MODEL_2_gold_checks.sql | quality gate on Gold (26 checks)
-- Who    : Person 2 (OLAP model)
-- Goal   : prove the model is complete, joins did not duplicate rows, totals match Silver
-- Before : MODEL_1 ran
-- Expect : 26 PASS, 0 FAIL -> tell Person 3 and the Power BI team that Gold is ready
-- =====================================================================

-- COMMAND ----------

USE CATALOG workspace;

CREATE OR REPLACE TABLE railway_gold.dq_gold AS
WITH checks AS (
  SELECT 1 AS check_id, 'Volume' AS area, 'fact_ticket rows (joins did not multiply rows)' AS check_name,
         31653 AS expected, (SELECT count(*) FROM railway_gold.fact_ticket) AS actual,
         'Higher = a join key is duplicated' AS note
  UNION ALL SELECT 2, 'Volume', 'fact_ticket revenue = silver revenue', 741921,
         (SELECT sum(price_gbp) FROM railway_gold.fact_ticket), 'Nothing lost between layers'
  UNION ALL SELECT 3, 'Trains', 'Trains rebuilt from tickets', 19871,
         (SELECT count(*) FROM railway_gold.fact_train), ''
  UNION ALL SELECT 4, 'Trains', 'Trains with more than one status', 0,
         (SELECT count(*) FROM railway_gold.fact_train WHERE status_variants > 1), 'All tickets on a train share one status'
  UNION ALL SELECT 5, 'Trains', 'Trains with more than one delay reason', 0,
         (SELECT count(*) FROM railway_gold.fact_train WHERE reason_variants > 1), 'All tickets on a train share one reason'
  UNION ALL SELECT 6, 'Trains', 'Disrupted trains', 1852,
         (SELECT sum(is_disrupted) FROM railway_gold.fact_train), ''
  UNION ALL SELECT 7, 'Enrichment match', 'Trains whose status differs from enrichment', 0,
         (SELECT count(*) FROM railway_gold.fact_train f LEFT JOIN railway_silver.trains_ref r ON r.train_key = f.train_key WHERE r.train_key IS NULL OR r.journey_status <> f.journey_status), ''
  UNION ALL SELECT 8, 'Enrichment match', 'Routes whose train count differs from enrichment', 0,
         (SELECT count(*) FROM (SELECT route_code, count(*) AS trains FROM railway_gold.fact_train GROUP BY route_code) a JOIN railway_silver.routes r ON r.route_code = a.route_code WHERE a.trains <> r.trains_ref), ''
  UNION ALL SELECT 9, 'Enrichment match', 'Slots whose run count differs from enrichment', 0,
         (SELECT count(*) FROM (SELECT slot_key, count(*) AS runs FROM railway_gold.fact_train GROUP BY slot_key) a JOIN railway_silver.timetable_slots_ref s ON s.slot_key = a.slot_key WHERE a.runs <> s.runs), ''
  UNION ALL SELECT 10, 'Enrichment match', 'Chronic slots (>= 10 runs and >= 50% disrupted)', 28,
         (SELECT count(*) FROM (SELECT slot_key, count(*) AS runs, avg(is_disrupted) AS rate FROM railway_gold.fact_train GROUP BY slot_key) a WHERE a.runs >= 10 AND a.rate >= 0.5), 'Same rule as the enrichment'
  UNION ALL SELECT 11, 'Model', 'Routes', 64,
         (SELECT count(*) FROM railway_gold.dim_route), ''
  UNION ALL SELECT 12, 'Model', 'Connection Required routes', 18,
         (SELECT count(*) FROM railway_gold.dim_route WHERE route_classification = 'Connection Required'), ''
  UNION ALL SELECT 13, 'Model', 'fact_ticket route codes missing in dim_route', 0,
         (SELECT count(*) FROM railway_gold.fact_ticket f LEFT JOIN railway_gold.dim_route r ON r.route_code = f.route_code WHERE r.route_code IS NULL), ''
  UNION ALL SELECT 14, 'Model', 'fact_ticket dates missing in dim_date', 0,
         (SELECT count(*) FROM railway_gold.fact_ticket f LEFT JOIN railway_gold.dim_date d ON d.calendar_date = f.journey_date WHERE d.calendar_date IS NULL), ''
  UNION ALL SELECT 15, 'Model', 'Route station codes missing in dim_station', 0,
         (SELECT count(*) FROM railway_gold.dim_route r LEFT JOIN railway_gold.dim_station d ON d.station_code = r.departure_station_code LEFT JOIN railway_gold.dim_station a ON a.station_code = r.arrival_station_code WHERE d.station_code IS NULL OR a.station_code IS NULL), ''
  UNION ALL SELECT 16, 'Model', 'Timetable slots', 576,
         (SELECT count(*) FROM railway_gold.dim_slot), ''
  UNION ALL SELECT 17, 'Model', 'Route-operator rows: Confirmed', 61,
         (SELECT count(*) FROM railway_gold.bridge_route_operator WHERE timetable_verification = 'Confirmed'), ''
  UNION ALL SELECT 18, 'Model', 'Route-operator rows: Not Confirmed', 19,
         (SELECT count(*) FROM railway_gold.bridge_route_operator WHERE timetable_verification = 'Not Confirmed'), 'Not verified in Dec 2023 timetable (does NOT mean did not run)'
  UNION ALL SELECT 19, 'Model', 'Not Confirmed used as main operator', 0,
         (SELECT count(*) FROM railway_gold.bridge_route_operator WHERE timetable_verification = 'Not Confirmed' AND is_main_operator = 1), ''
  UNION ALL SELECT 20, 'Special cases', 'Tickets on WAKX / WARX routes', 30,
         (SELECT count(*) FROM railway_gold.fact_ticket WHERE route_code LIKE '%WAKX' OR route_code LIKE '%WARX'), 'Wakefield / Warrington stay unidentified'
  UNION ALL SELECT 21, 'Special cases', 'Tickets on Connection Required routes', 5018,
         (SELECT count(*) FROM railway_gold.fact_ticket f JOIN railway_gold.dim_route r ON r.route_code = f.route_code WHERE r.route_classification = 'Connection Required'), ''
  UNION ALL SELECT 22, 'Special cases', 'Tickets with scheme status Range', 5033,
         (SELECT count(*) FROM railway_gold.fact_ticket WHERE scheme_status = 'Range'), '18 connection routes + YRK-WAKX'
  UNION ALL SELECT 23, 'Compensation', 'Estimated compensation, single basis, MIN (GBP)', 46221.0,
         (SELECT sum(est_comp_single_min_gbp) FROM railway_gold.fact_ticket), 'Estimate, not money paid'
  UNION ALL SELECT 24, 'Compensation', 'Estimated compensation, single basis, MAX (GBP)', 46357.0,
         (SELECT sum(est_comp_single_max_gbp) FROM railway_gold.fact_ticket), 'Estimate, not money paid'
  UNION ALL SELECT 25, 'Compensation', 'Refund upper bound for cancelled tickets (GBP)', 45456,
         (SELECT sum(refund_upper_bound_gbp) FROM railway_gold.fact_ticket), 'Maximum exposure, not refunds paid'
  UNION ALL SELECT 26, 'Compensation', 'Tickets entitled to Delay Repay', 1768,
         (SELECT count(*) FROM railway_gold.fact_ticket WHERE delay_repay_entitlement = 'Entitled'), ''
)
SELECT check_id, area, check_name,
       CAST(expected AS DECIMAL(18,2)) AS expected,
       CAST(actual   AS DECIMAL(18,2)) AS actual,
       CASE WHEN round(CAST(actual AS DECIMAL(18,2)), 2) = round(CAST(expected AS DECIMAL(18,2)), 2)
            THEN 'PASS' ELSE 'FAIL' END AS status,
       note,
       current_timestamp() AS checked_at
FROM checks;

-- COMMAND ----------

-- Summary: the goal is PASS only, no FAIL
SELECT status, count(*) AS checks FROM railway_gold.dq_gold GROUP BY status;

-- COMMAND ----------

-- Anything to investigate (empty result = good)
SELECT * FROM railway_gold.dq_gold WHERE status = 'FAIL' ORDER BY check_id;