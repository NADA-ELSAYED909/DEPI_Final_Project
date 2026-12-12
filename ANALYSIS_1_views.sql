-- Databricks notebook source
-- =====================================================================
-- ANALYSIS_1_views.sql | 10 business questions answered in SQL (saved as views)
-- Who : Person 3 (SQL analysis)
-- Goal : each view answers ONE question that needs logic, not just a chart
-- Before : Person 2 said Gold is ready (26 PASS)
-- Expect : each SELECT at the end returns rows
-- =====================================================================

-- COMMAND ----------

USE CATALOG workspace;

-- COMMAND ----------

-- Q1 | Which denominator tells the truth: tickets or trains?
CREATE OR REPLACE VIEW railway_gold.v_q1_kpi_by_grain AS
SELECT 'Ticket level' AS grain, count(*) AS units,
       round(100.0 * sum(is_on_time) / count(*), 2) AS on_time_pct,
       round(100.0 * sum(is_delayed) / count(*), 2) AS delayed_pct,
       round(100.0 * sum(is_cancelled) / count(*), 2) AS cancelled_pct,
       round(100.0 * sum(is_disrupted) / count(*), 2) AS disrupted_pct
FROM railway_gold.fact_ticket
UNION ALL
SELECT 'Train level', count(*),
       round(100.0 * sum(is_on_time) / count(*), 2),
       round(100.0 * sum(is_delayed) / count(*), 2),
       round(100.0 * sum(is_cancelled) / count(*), 2),
       round(100.0 * sum(is_disrupted) / count(*), 2)
FROM railway_gold.fact_train;

-- COMMAND ----------

-- Q2 | Are disrupted trains busier? (passengers affected per disrupted train)
CREATE OR REPLACE VIEW railway_gold.v_q2_tickets_per_train AS
SELECT CASE WHEN is_disrupted = 1 THEN 'Disrupted trains' ELSE 'On-time trains' END AS train_group,
       count(*) AS trains,
       sum(tickets) AS tickets,
       round(avg(tickets), 2) AS avg_tickets_per_train,
       round(100.0 * sum(tickets) / sum(sum(tickets)) OVER (), 1) AS share_of_tickets_pct
FROM railway_gold.fact_train
GROUP BY CASE WHEN is_disrupted = 1 THEN 'Disrupted trains' ELSE 'On-time trains' END;

-- COMMAND ----------

-- Q3 | Which timetable slots create most of the disruption? (Pareto)
CREATE OR REPLACE VIEW railway_gold.v_q3_slot_pareto AS
WITH s AS (
  SELECT slot_key, route_code,
         count(*) AS runs,
         sum(is_disrupted) AS disrupted_runs,
         sum(tickets) AS tickets,
         sum(revenue_gbp) AS revenue_gbp
  FROM railway_gold.fact_train
  GROUP BY slot_key, route_code
)
SELECT slot_key, route_code, runs, disrupted_runs, tickets, revenue_gbp,
       round(1.0 * disrupted_runs / runs, 3) AS disruption_rate,
       CASE WHEN runs >= 10 AND 1.0 * disrupted_runs / runs >= 0.5 THEN 1 ELSE 0 END AS is_chronic,
       RANK() OVER (ORDER BY disrupted_runs DESC) AS rank_by_disrupted_runs,
       round(100.0 * SUM(disrupted_runs) OVER (ORDER BY disrupted_runs DESC, slot_key
                                               ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW)
             / SUM(disrupted_runs) OVER (), 1) AS cumulative_share_pct
FROM s
WHERE disrupted_runs > 0;

-- COMMAND ----------

-- Q4 | Is disruption persistent? Longest run of consecutive disrupted days per route
-- (gaps-and-islands technique)
-- NOTE: CAST(rn AS INT) added because date_sub expects INT and ROW_NUMBER returns BIGINT (ANSI mode)
CREATE OR REPLACE VIEW railway_gold.v_q4_route_streaks AS
WITH d AS (
  SELECT DISTINCT route_code, journey_date
  FROM railway_gold.fact_train
  WHERE is_disrupted = 1
),
n AS (
  SELECT route_code, journey_date,
         ROW_NUMBER() OVER (PARTITION BY route_code ORDER BY journey_date) AS rn
  FROM d
),
g AS (
  SELECT route_code, journey_date, date_sub(journey_date, CAST(rn AS INT)) AS island_id
  FROM n
),
islands AS (
  SELECT route_code, island_id,
         min(journey_date) AS streak_start, max(journey_date) AS streak_end, count(*) AS streak_days
  FROM g
  GROUP BY route_code, island_id
),
best AS (
  SELECT route_code, streak_start, streak_end, streak_days,
         ROW_NUMBER() OVER (PARTITION BY route_code ORDER BY streak_days DESC, streak_start) AS pick
  FROM islands
)
SELECT route_code, streak_start, streak_end, streak_days,
       RANK() OVER (ORDER BY streak_days DESC) AS rank_longest
FROM best
WHERE pick = 1;

-- COMMAND ----------

-- Q5 | Where is revenue exposed? Disrupted revenue and estimated compensation by route
CREATE OR REPLACE VIEW railway_gold.v_q5_revenue_exposure AS
SELECT f.route_code, r.route_name, r.route_classification,
       count(*) AS tickets,
       sum(f.price_gbp) AS revenue_gbp,
       sum(f.is_disrupted) AS disrupted_tickets,
       sum(CASE WHEN f.is_disrupted = 1 THEN f.price_gbp ELSE 0 END) AS disrupted_revenue_gbp,
       round(100.0 * sum(CASE WHEN f.is_disrupted = 1 THEN f.price_gbp ELSE 0 END)
             / sum(f.price_gbp), 1) AS disrupted_revenue_pct,
       sum(f.est_comp_single_min_gbp) AS est_comp_min_gbp,
       sum(f.est_comp_single_max_gbp) AS est_comp_max_gbp,
       sum(f.refund_upper_bound_gbp) AS refund_upper_bound_gbp,
       RANK() OVER (ORDER BY sum(CASE WHEN f.is_disrupted = 1 THEN f.price_gbp ELSE 0 END) DESC)
         AS rank_by_disrupted_revenue
FROM railway_gold.fact_ticket f
JOIN railway_gold.dim_route r ON r.route_code = f.route_code
GROUP BY f.route_code, r.route_name, r.route_classification;

-- COMMAND ----------

-- Q6 | The compensation gap: who was (estimated) entitled but did not ask?
CREATE OR REPLACE VIEW railway_gold.v_q6_compensation_gap AS
SELECT compensation_gap_class,
       count(*) AS tickets,
       round(100.0 * count(*) / sum(count(*)) OVER (), 1) AS pct_of_disrupted_tickets,
       sum(est_comp_single_min_gbp) AS est_comp_min_gbp,
       sum(est_comp_single_max_gbp) AS est_comp_max_gbp,
       sum(refund_upper_bound_gbp) AS refund_upper_bound_gbp
FROM railway_gold.fact_ticket
WHERE is_disrupted = 1
GROUP BY compensation_gap_class;

-- COMMAND ----------

-- Q7 | Fare-rule audit: how much cheaper is a railcard / an Advance ticket?
CREATE OR REPLACE VIEW railway_gold.v_q7_fare_rules AS
WITH p AS (
  SELECT route_code, ticket_type, ticket_class, railcard,
         avg(price_gbp) AS avg_price, count(*) AS n
  FROM railway_gold.fact_ticket
  GROUP BY route_code, ticket_type, ticket_class, railcard
)
SELECT 'Railcard vs no railcard' AS comparison, p.railcard AS compared_group,
       count(*) AS comparable_groups,
       round(avg(p.avg_price / b.avg_price), 3) AS avg_price_ratio,
       round(1 - avg(p.avg_price / b.avg_price), 3) AS implied_discount
FROM p
JOIN p AS b
  ON b.route_code = p.route_code AND b.ticket_type = p.ticket_type
 AND b.ticket_class = p.ticket_class AND b.railcard = 'None'
WHERE p.railcard <> 'None'
GROUP BY p.railcard
UNION ALL
SELECT 'Ticket type vs Anytime', p.ticket_type,
       count(*),
       round(avg(p.avg_price / b.avg_price), 3),
       round(1 - avg(p.avg_price / b.avg_price), 3)
FROM p
JOIN p AS b
  ON b.route_code = p.route_code AND b.ticket_class = p.ticket_class
 AND b.railcard = p.railcard AND b.ticket_type = 'Anytime'
WHERE p.ticket_type <> 'Anytime'
GROUP BY p.ticket_type;

-- COMMAND ----------

-- Q8 | When do people buy? Booking lead time by ticket type and channel
CREATE OR REPLACE VIEW railway_gold.v_q8_booking_lead AS
SELECT ticket_type, purchase_type,
       count(*) AS tickets,
       round(avg(booking_lead_days), 1) AS avg_lead_days,
       percentile_cont(0.5) WITHIN GROUP (ORDER BY booking_lead_days) AS median_lead_days,
       percentile_cont(0.9) WITHIN GROUP (ORDER BY booking_lead_days) AS p90_lead_days,
       max(booking_lead_days) AS max_lead_days,
       round(100.0 * sum(CASE WHEN booking_lead_days = 0 THEN 1 ELSE 0 END) / count(*), 1) AS same_day_pct
FROM railway_gold.fact_ticket
GROUP BY ticket_type, purchase_type;

-- COMMAND ----------

-- Q9 | Who asks for refunds? Refund-request rate among disrupted tickets
CREATE OR REPLACE VIEW railway_gold.v_q9_refund_matrix AS
SELECT journey_status, ticket_type, railcard,
       count(*) AS disrupted_tickets,
       sum(is_refund_requested) AS refund_requests,
       round(100.0 * sum(is_refund_requested) / count(*), 1) AS refund_request_rate_pct,
       CASE WHEN count(*) >= 30 THEN 'OK' ELSE 'Small sample (< 30)' END AS sample_flag
FROM railway_gold.fact_ticket
WHERE is_disrupted = 1
GROUP BY journey_status, ticket_type, railcard;

-- COMMAND ----------

-- Q10 | Route scorecard: where should management act first?
CREATE OR REPLACE VIEW railway_gold.v_q10_route_scorecard AS
WITH tr AS (
  SELECT route_code, count(*) AS trains, sum(is_disrupted) AS disrupted_trains
  FROM railway_gold.fact_train GROUP BY route_code
),
tk AS (
  SELECT route_code, count(*) AS tickets, sum(price_gbp) AS revenue_gbp,
         sum(CASE WHEN is_disrupted = 1 THEN price_gbp ELSE 0 END) AS disrupted_revenue_gbp,
         sum(is_refund_requested) AS refund_requests,
         sum(est_comp_single_max_gbp) AS est_comp_max_gbp
  FROM railway_gold.fact_ticket GROUP BY route_code
)
SELECT r.route_code, r.route_name, r.route_classification, r.main_operator,
       tr.trains, tr.disrupted_trains,
       round(100.0 * tr.disrupted_trains / tr.trains, 1) AS train_disruption_rate_pct,
       tk.tickets, tk.revenue_gbp, tk.disrupted_revenue_gbp, tk.refund_requests, tk.est_comp_max_gbp,
       DENSE_RANK() OVER (ORDER BY tr.disrupted_trains DESC) AS rank_disrupted_trains,
       DENSE_RANK() OVER (ORDER BY tk.disrupted_revenue_gbp DESC) AS rank_disrupted_revenue,
       CASE WHEN tr.trains < 50 THEN 'Low volume (< 50 trains): read the rate with care' ELSE 'OK' END AS volume_note
FROM railway_gold.dim_route r
JOIN tr ON tr.route_code = r.route_code
JOIN tk ON tk.route_code = r.route_code;

-- COMMAND ----------

-- Read the answers (one SELECT per cell so every result shows)
SELECT * FROM railway_gold.v_q1_kpi_by_grain;

-- COMMAND ----------

SELECT * FROM railway_gold.v_q3_slot_pareto ORDER BY rank_by_disrupted_runs LIMIT 20;

-- COMMAND ----------

SELECT * FROM railway_gold.v_q4_route_streaks ORDER BY rank_longest LIMIT 10;

-- COMMAND ----------

SELECT * FROM railway_gold.v_q10_route_scorecard ORDER BY rank_disrupted_trains LIMIT 10;