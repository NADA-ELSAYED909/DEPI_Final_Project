-- Databricks notebook source
-- =====================================================================
-- MODEL_5_powerbi_handover.sql | hand the model to the Power BI team
-- Who    : Person 2 (OLAP model)
-- Goal   : test the Power BI connection, or export the tables to CSV if it does not work
-- Before : MODEL_1..3 ran
-- Expect : Power BI sees the tables, or 8 CSV files with the row counts below
-- =====================================================================

-- COMMAND ----------

USE CATALOG workspace;

-- 1) Connection test: Power BI Desktop > Get data > search "Azure Databricks" or "Databricks"
--    Server Hostname + HTTP Path = SQL Warehouses > your warehouse > Connection details.
--    If Power BI can open this table, the direct connection works.
CREATE OR REPLACE TABLE railway_gold.connection_test AS
SELECT 1 AS id, 'Power BI can read Databricks' AS message;

-- COMMAND ----------

-- 2) After the test works, remove the test table
DROP TABLE IF EXISTS railway_gold.connection_test;

-- COMMAND ----------

-- 3) Plan B (only if the connection does not work): run each line alone,
--    then Download > CSV, and compare the row count with the comment.
SELECT * FROM railway_gold.fact_ticket;            -- expect 31,653 rows
SELECT * FROM railway_gold.fact_train;             -- expect 19,871 rows
SELECT * FROM railway_gold.dim_route;              -- expect 64 rows
SELECT * FROM railway_gold.dim_station;            -- expect 31 rows
SELECT * FROM railway_gold.dim_operator;           -- expect 14 rows
SELECT * FROM railway_gold.dim_slot;               -- expect 576 rows
SELECT * FROM railway_gold.dim_date;               -- expect 152 rows
SELECT * FROM railway_gold.bridge_route_operator;  -- expect 80 rows