-- Databricks notebook source
-- =====================================================================
-- MODEL_3_kpi_reference.sql | one official number per KPI
-- Who    : Person 2 (OLAP model)
-- Goal   : the reference values every DAX measure in Power BI must reproduce
-- Before : MODEL_2 = 26 PASS
-- Expect : tickets 31,653 | revenue 741,921 | on-time 86.82% (tickets) / 90.68% (trains)
-- =====================================================================

-- COMMAND ----------

USE CATALOG workspace;

CREATE OR REPLACE VIEW railway_gold.v_kpi_reference AS
SELECT
  count(*)                                                        AS tickets,
  sum(price_gbp)                                                  AS total_revenue_gbp,
  round(100.0 * sum(is_on_time)   / count(*), 2)                  AS on_time_pct_tickets,
  round(100.0 * sum(is_delayed)   / count(*), 2)                  AS delayed_pct_tickets,
  round(100.0 * sum(is_cancelled) / count(*), 2)                  AS cancelled_pct_tickets,
  round(avg(CASE WHEN is_delayed = 1 THEN delay_minutes END), 1)  AS avg_delay_min_delayed_tickets,
  sum(is_refund_requested)                                        AS refund_requests,
  round(100.0 * sum(is_refund_requested) / sum(is_disrupted), 2)  AS refund_rate_pct_of_disrupted,
  round(100.0 * sum(is_refund_requested) / count(*), 2)           AS refund_rate_pct_of_all,
  sum(est_comp_single_min_gbp)                                    AS est_comp_single_min_gbp,
  sum(est_comp_single_max_gbp)                                    AS est_comp_single_max_gbp,
  sum(refund_upper_bound_gbp)                                     AS refund_upper_bound_gbp
FROM railway_gold.fact_ticket;

CREATE OR REPLACE VIEW railway_gold.v_kpi_reference_trains AS
SELECT
  count(*)                                                        AS trains,
  round(100.0 * sum(is_on_time)   / count(*), 2)                  AS on_time_pct_trains,
  round(100.0 * sum(is_disrupted) / count(*), 2)                  AS disrupted_pct_trains,
  round(avg(CASE WHEN is_delayed = 1 THEN delay_minutes END), 1)  AS avg_delay_min_delayed_trains
FROM railway_gold.fact_train;

-- COMMAND ----------

SELECT * FROM railway_gold.v_kpi_reference;
SELECT * FROM railway_gold.v_kpi_reference_trains;