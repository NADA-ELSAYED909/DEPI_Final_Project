-- Databricks notebook source
-- =====================================================================
-- ELT_4_silver_checks.sql | quality gate on Silver (28 checks)
-- Who    : Person 1 (ELT)
-- Goal   : prove that nothing was lost or broken between the CSV files and Silver
-- Before : ELT_3 ran
-- Expect : 28 PASS, 0 FAIL -> tell Person 2 that Silver is ready
-- =====================================================================

-- COMMAND ----------

USE CATALOG workspace;

CREATE OR REPLACE TABLE railway_silver.dq_silver AS
WITH checks AS (
  SELECT 1 AS check_id, 'Volume' AS area, 'Tickets in silver' AS check_name,
         31653 AS expected, (SELECT count(*) FROM railway_silver.tickets) AS actual,
         'Golden rule: 31,653 rows in = 31,653 rows out' AS note
  UNION ALL SELECT 2, 'Volume', 'Distinct Transaction ID', 31653,
         (SELECT count(DISTINCT transaction_id) FROM railway_silver.tickets), 'No duplicate tickets'
  UNION ALL SELECT 3, 'Volume', 'Tickets without a link row', 0,
         (SELECT count(*) FROM railway_silver.tickets t LEFT JOIN railway_silver.ticket_links l ON l.transaction_id = t.transaction_id WHERE l.transaction_id IS NULL), 'Every ticket needs its route / slot / train keys'
  UNION ALL SELECT 4, 'Volume', 'Tickets without a compensation row', 0,
         (SELECT count(*) FROM railway_silver.tickets t LEFT JOIN railway_silver.ticket_compensation c ON c.transaction_id = t.transaction_id WHERE c.transaction_id IS NULL), 'One compensation estimate per ticket'
  UNION ALL SELECT 5, 'Parsing', 'Journey date not parsed (NULL)', 0,
         (SELECT count(*) FROM railway_silver.tickets WHERE journey_date IS NULL), 'Date format must be yyyy-MM-dd'
  UNION ALL SELECT 6, 'Parsing', 'Purchase timestamp not parsed (NULL)', 0,
         (SELECT count(*) FROM railway_silver.tickets WHERE purchase_ts IS NULL), 'Date + time of purchase'
  UNION ALL SELECT 7, 'Parsing', 'Price not parsed (NULL)', 0,
         (SELECT count(*) FROM railway_silver.tickets WHERE price_gbp IS NULL), 'Price must be numeric'
  UNION ALL SELECT 8, 'Parsing', 'Scheduled arrival not parsed (NULL)', 0,
         (SELECT count(*) FROM railway_silver.tickets WHERE sched_arrival_ts IS NULL), 'Time format must be HH:mm:ss'
  UNION ALL SELECT 9, 'Totals', 'Total revenue (GBP)', 741921,
         (SELECT sum(price_gbp) FROM railway_silver.tickets), 'Sum of ticket prices'
  UNION ALL SELECT 10, 'Totals', 'On Time tickets', 27481,
         (SELECT sum(is_on_time) FROM railway_silver.tickets), ''
  UNION ALL SELECT 11, 'Totals', 'Delayed tickets', 2292,
         (SELECT sum(is_delayed) FROM railway_silver.tickets), ''
  UNION ALL SELECT 12, 'Totals', 'Cancelled tickets', 1880,
         (SELECT sum(is_cancelled) FROM railway_silver.tickets), ''
  UNION ALL SELECT 13, 'Totals', 'Refund requests (Yes)', 1118,
         (SELECT sum(is_refund_requested) FROM railway_silver.tickets), ''
  UNION ALL SELECT 14, 'Totals', 'Railcard = None (a real value)', 20918,
         (SELECT count(*) FROM railway_silver.tickets WHERE railcard = 'None'), 'None must not become NULL'
  UNION ALL SELECT 15, 'Totals', 'Railcard NULL', 0,
         (SELECT count(*) FROM railway_silver.tickets WHERE railcard IS NULL), ''
  UNION ALL SELECT 16, 'Logic', 'Blank actual arrival on a non-cancelled ticket', 0,
         (SELECT count(*) FROM railway_silver.tickets WHERE actual_arrival_ts IS NULL AND is_cancelled = 0), ''
  UNION ALL SELECT 17, 'Logic', 'Blank actual arrival (all = cancelled)', 1880,
         (SELECT count(*) FROM railway_silver.tickets WHERE actual_arrival_ts IS NULL), ''
  UNION ALL SELECT 18, 'Logic', 'Disrupted ticket without a reason', 0,
         (SELECT count(*) FROM railway_silver.tickets WHERE is_disrupted = 1 AND delay_reason IS NULL), ''
  UNION ALL SELECT 19, 'Logic', 'On-time ticket with a reason', 0,
         (SELECT count(*) FROM railway_silver.tickets WHERE is_on_time = 1 AND delay_reason IS NOT NULL), ''
  UNION ALL SELECT 20, 'Logic', 'Purchased after the journey date', 0,
         (SELECT count(*) FROM railway_silver.tickets WHERE purchase_date > journey_date), ''
  UNION ALL SELECT 21, 'Logic', 'Overnight arrivals (+1 day)', 961,
         (SELECT sum(overnight_arrival_flag) FROM railway_silver.tickets), 'Not an error: arrival after midnight'
  UNION ALL SELECT 22, 'Logic', 'Negative delay minutes', 0,
         (SELECT count(*) FROM railway_silver.tickets WHERE delay_minutes < 0), ''
  UNION ALL SELECT 23, 'Logic', 'Delayed but under 15 min (flag only)', 411,
         (SELECT sum(delayed_under_15_flag) FROM railway_silver.tickets), '18 at 0 min + 393 at 1-14 min, status kept'
  UNION ALL SELECT 24, 'Enrichment match', 'Delay minutes different from enrichment', 0,
         (SELECT count(*) FROM railway_silver.tickets t JOIN railway_silver.ticket_links l ON l.transaction_id = t.transaction_id WHERE coalesce(t.delay_minutes, -1) <> coalesce(l.delay_minutes_ref, -1)), 'Independent recomputation'
  UNION ALL SELECT 25, 'Enrichment match', 'Booking lead days different from enrichment', 0,
         (SELECT count(*) FROM railway_silver.tickets t JOIN railway_silver.ticket_links l ON l.transaction_id = t.transaction_id WHERE t.booking_lead_days <> l.booking_lead_days_ref), ''
  UNION ALL SELECT 26, 'After cleaning', 'Tickets with a delay reason', 4172,
         (SELECT count(*) FROM railway_silver.tickets WHERE delay_reason IS NOT NULL), 'Must not change after cleaning'
  UNION ALL SELECT 27, 'After cleaning', 'Distinct delay reasons', 5,
         (SELECT count(DISTINCT delay_reason) FROM railway_silver.tickets), 'Cleaned file: 5 labels after the merges'
  UNION ALL SELECT 28, 'After cleaning', 'Old spellings still present', 0,
         (SELECT count(*) FROM railway_silver.tickets WHERE delay_reason IN ('Signal Failure', 'Weather', 'Staffing')), 'The cleaning merged these into the other spelling'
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
SELECT status, count(*) AS checks FROM railway_silver.dq_silver GROUP BY status;

-- COMMAND ----------

-- Anything to investigate (empty result = good)
SELECT * FROM railway_silver.dq_silver WHERE status = 'FAIL' ORDER BY check_id;
