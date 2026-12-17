-- Databricks notebook source
-- =====================================================================
-- ANALYSIS_2_olap_operations.sql | the 5 OLAP operations on our galaxy schema
-- Who : Person 3 (SQL analysis)
-- Goal : show roll-up, drill-down, slice, dice and pivot with real business questions
-- Before : ANALYSIS_1 ran
-- Expect : see the expected numbers in your PDF, section 7
-- =====================================================================

-- COMMAND ----------

USE CATALOG workspace;

-- COMMAND ----------

-- 1) ROLL-UP: revenue and disruption by month, with month subtotals and a grand total
-- level 0 = month + ticket type | 1 = month total | 3 = grand total
SELECT d.year_month, f.ticket_type,
       count(*) AS tickets,
       sum(f.price_gbp) AS revenue_gbp,
       round(100.0 * sum(f.is_disrupted) / count(*), 1) AS disrupted_pct,
       grouping_id(d.year_month, f.ticket_type) AS level
FROM railway_gold.fact_ticket f
JOIN railway_gold.dim_date d ON d.calendar_date = f.journey_date
GROUP BY ROLLUP (d.year_month, f.ticket_type)
ORDER BY d.year_month NULLS LAST, f.ticket_type NULLS LAST;

-- COMMAND ----------

-- 2) DRILL-DOWN: from the worst route to its timetable slots (trains, not tickets)
SELECT route_code, slot_key,
       count(*) AS trains,
       sum(is_disrupted) AS disrupted_trains,
       round(100.0 * sum(is_disrupted) / count(*), 1) AS disruption_rate_pct
FROM railway_gold.fact_train
WHERE route_code = 'LIV-EUS'
GROUP BY ROLLUP (route_code, slot_key)
ORDER BY slot_key NULLS FIRST;

-- COMMAND ----------

-- 3) SLICE: fix ONE dimension value (March 2024) and look at the rest
SELECT f.journey_status, count(*) AS tickets, sum(f.price_gbp) AS revenue_gbp
FROM railway_gold.fact_ticket f
JOIN railway_gold.dim_date d ON d.calendar_date = f.journey_date
WHERE d.year_month = '2024-03'
GROUP BY f.journey_status
ORDER BY tickets DESC;

-- COMMAND ----------

-- 4) DICE: fix SEVERAL dimensions (Advance + First Class + bought Online), compare by railcard
SELECT railcard, count(*) AS tickets, round(avg(price_gbp), 2) AS avg_price_gbp,
       round(100.0 * sum(is_disrupted) / count(*), 1) AS disrupted_pct
FROM railway_gold.fact_ticket
WHERE ticket_type = 'Advance' AND ticket_class = 'First Class' AND purchase_type = 'Online'
GROUP BY railcard
ORDER BY tickets DESC;

-- COMMAND ----------

-- 5) PIVOT: train status by month, one column per status
SELECT * FROM (
  SELECT d.month_number, d.month_name, f.journey_status, 1 AS one_train
  FROM railway_gold.fact_train f
  JOIN railway_gold.dim_date d ON d.calendar_date = f.journey_date
)
PIVOT (sum(one_train) FOR journey_status IN ('On Time' AS on_time, 'Delayed' AS delayed, 'Cancelled' AS cancelled))
ORDER BY month_number;

-- COMMAND ----------

-- 6) CUBE: every combination of ticket class x purchase channel, with all subtotals
SELECT ticket_class, purchase_type, count(*) AS tickets, sum(price_gbp) AS revenue_gbp
FROM railway_gold.fact_ticket
GROUP BY CUBE (ticket_class, purchase_type)
ORDER BY ticket_class NULLS LAST, purchase_type NULLS LAST;
