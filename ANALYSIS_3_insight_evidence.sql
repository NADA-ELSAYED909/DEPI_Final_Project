-- Databricks notebook source
-- =====================================================================
-- ANALYSIS_3_insight_evidence.sql | the exact number behind every insight card
-- Who : Person 3 (SQL analysis)
-- Goal : one query per insight; copy the result into the insight card in your PDF
-- Before : ANALYSIS_1 ran
-- Expect : the numbers in your PDF, section 5 (small differences = check with Person 2)
-- =====================================================================

-- COMMAND ----------

USE CATALOG workspace;

-- COMMAND ----------

-- S1 | Tickets vs trains: two honest denominators
SELECT * FROM railway_gold.v_q1_kpi_by_grain;

-- COMMAND ----------

-- S1 | ... because disrupted trains carry more passengers
SELECT * FROM railway_gold.v_q2_tickets_per_train;

-- COMMAND ----------

-- S2 | The Euston pattern: share of all disrupted trains on the two routes into London Euston
SELECT sum(is_disrupted) AS disrupted_trains_liv_man_to_euston,
       round(100.0 * sum(is_disrupted) / (SELECT sum(is_disrupted) FROM railway_gold.fact_train), 1)
         AS share_of_all_disrupted_trains_pct
FROM railway_gold.fact_train
WHERE route_code IN ('LIV-EUS', 'MAN-EUS');

-- COMMAND ----------

-- S2 | ... their share of the revenue on disrupted journeys
SELECT round(100.0 * sum(CASE WHEN route_code IN ('LIV-EUS', 'MAN-EUS') THEN disrupted_revenue_gbp ELSE 0 END)
             / sum(disrupted_revenue_gbp), 1) AS share_of_disrupted_revenue_pct
FROM railway_gold.v_q5_revenue_exposure;

-- COMMAND ----------

-- S2 | ... and the few departure times behind it (slots with 10+ disrupted trains)
SELECT route_code, slot_key,
       count(*) AS trains,
       sum(is_disrupted) AS disrupted_trains,
       round(100.0 * sum(is_disrupted) / count(*), 1) AS disruption_rate_pct
FROM railway_gold.fact_train
WHERE route_code IN ('LIV-EUS', 'MAN-EUS')
GROUP BY route_code, slot_key
HAVING sum(is_disrupted) >= 10
ORDER BY route_code, disrupted_trains DESC;

-- COMMAND ----------

-- S3 | Chronic slots and the Pareto share of the top 10 slots
SELECT sum(is_chronic) AS chronic_slots,
       count(*) AS slots_with_disruption,
       max(CASE WHEN rn = 10 THEN cumulative_share_pct END) AS top10_share_of_disrupted_trains_pct
FROM (SELECT *, ROW_NUMBER() OVER (ORDER BY disrupted_runs DESC, slot_key) AS rn
      FROM railway_gold.v_q3_slot_pareto) AS p;

-- COMMAND ----------

-- S4 | Longest run of consecutive disrupted days
SELECT * FROM railway_gold.v_q4_route_streaks ORDER BY rank_longest, route_code LIMIT 5;

-- COMMAND ----------

-- S5 | Revenue on disrupted journeys (total and worst routes)
SELECT sum(disrupted_revenue_gbp) AS disrupted_revenue_gbp, sum(revenue_gbp) AS revenue_gbp,
       round(100.0 * sum(disrupted_revenue_gbp) / sum(revenue_gbp), 1) AS disrupted_revenue_pct
FROM railway_gold.v_q5_revenue_exposure;

-- COMMAND ----------

SELECT route_code, route_name, tickets, revenue_gbp, disrupted_revenue_gbp, disrupted_revenue_pct
FROM railway_gold.v_q5_revenue_exposure
ORDER BY rank_by_disrupted_revenue LIMIT 5;

-- COMMAND ----------

-- S6 | The compensation gap (estimates under Delay Repay rules, not money paid)
SELECT * FROM railway_gold.v_q6_compensation_gap ORDER BY tickets DESC;

-- COMMAND ----------

-- S6 | ... share of entitled tickets that never asked
SELECT count(*) AS entitled_tickets,
       sum(is_refund_requested) AS requested,
       round(100.0 * (count(*) - sum(is_refund_requested)) / count(*), 1) AS not_requested_pct
FROM railway_gold.fact_ticket
WHERE delay_repay_entitlement = 'Entitled';

-- COMMAND ----------

-- S7 | Fare rules hidden in the prices
SELECT * FROM railway_gold.v_q7_fare_rules;

-- COMMAND ----------

-- S8 | How early people buy
SELECT * FROM railway_gold.v_q8_booking_lead ORDER BY ticket_type, purchase_type;

-- COMMAND ----------

-- S9 | Refund requests: cancelled vs delayed
SELECT journey_status, count(*) AS disrupted_tickets, sum(is_refund_requested) AS refund_requests,
       round(100.0 * sum(is_refund_requested) / count(*), 1) AS refund_rate_pct
FROM railway_gold.fact_ticket
WHERE is_disrupted = 1
GROUP BY journey_status;

-- COMMAND ----------

-- S9 | ... and the groups that ask most (only groups with 30+ tickets)
SELECT * FROM railway_gold.v_q9_refund_matrix WHERE sample_flag = 'OK' ORDER BY refund_request_rate_pct DESC;

-- COMMAND ----------

-- S10 | Where management should act first
SELECT route_code, route_name, trains, disrupted_trains, train_disruption_rate_pct,
       disrupted_revenue_gbp, rank_disrupted_trains, rank_disrupted_revenue, volume_note
FROM railway_gold.v_q10_route_scorecard
ORDER BY rank_disrupted_trains LIMIT 10;