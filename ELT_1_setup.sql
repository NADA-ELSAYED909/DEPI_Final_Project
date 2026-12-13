-- Databricks notebook source
-- =====================================================================
-- ELT_1_setup.sql | creates the 3 layers and the upload folder
-- Who    : Person 1 (ELT)
-- Goal   : schemas railway_bronze / railway_silver / railway_gold + volume raw_files
-- Before : a Databricks Free Edition account, SQL Editor connected to the SQL warehouse
-- Expect : step 3 shows 3 schemas
-- =====================================================================

-- COMMAND ----------

-- 1) Where am I? Free Edition normally answers: workspace | default
SELECT current_catalog() AS catalog_name, current_schema() AS schema_name;

-- COMMAND ----------

-- 2) Create the layers. If step 1 showed another catalog name, replace 'workspace' in every file.
USE CATALOG workspace;
CREATE SCHEMA IF NOT EXISTS railway_bronze COMMENT 'Bronze: CSV files loaded exactly as received (all columns STRING)';
CREATE SCHEMA IF NOT EXISTS railway_silver COMMENT 'Silver: typed, conformed tables with derived columns';
CREATE SCHEMA IF NOT EXISTS railway_gold   COMMENT 'Gold: star schema for Power BI, analysis views, quality results';
CREATE VOLUME IF NOT EXISTS railway_bronze.raw_files COMMENT 'Landing folder for the 11 CSV files';

-- COMMAND ----------

-- 3) Check: you should see railway_bronze, railway_gold, railway_silver
SHOW SCHEMAS IN workspace LIKE 'railway*';
