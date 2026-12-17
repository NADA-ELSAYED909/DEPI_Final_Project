-- Databricks notebook source
-- =====================================================================
-- MODEL_4_document_keys.sql | comments, keys, rules, history, lineage
-- Who    : Person 2 (OLAP model)
-- Goal   : make Gold self-documenting: what each table is, its keys and its rules
-- Before : MODEL_1 and MODEL_2 ran (re-run this file after every rebuild of Gold)
-- Expect : no errors; DESCRIBE HISTORY lists versions; lineage screenshot taken
-- =====================================================================

-- COMMAND ----------

USE CATALOG workspace;

-- COMMAND ----------

-- 1) Table comments (show in Catalog Explorer and help Genie)
COMMENT ON TABLE railway_gold.fact_ticket IS
  'One row per ticket (31,653). Grain: transaction_id. Built from silver.tickets + ticket_links + ticket_compensation.';
COMMENT ON TABLE railway_gold.fact_train IS
  'One row per train run (19,871) = journey date + route + departure time. Rebuilt from tickets.';
COMMENT ON TABLE railway_gold.dim_route IS
  '64 routes. Classification from the National Rail Timetable Dec 2023 (46 Direct Service, 18 Connection Required).';
COMMENT ON TABLE railway_gold.dim_station IS
  '31 stations. WAKX / WARX are temporary keys for Wakefield / Warrington (unidentified, no coordinates).';
COMMENT ON TABLE railway_gold.dq_gold IS
  'Data-quality gate on Gold. Every check must be PASS before handover to Power BI.';

-- COMMAND ----------

-- 2) Column comments on the columns people misread most
ALTER TABLE railway_gold.fact_ticket ALTER COLUMN delay_minutes
  COMMENT 'Actual minus scheduled arrival in minutes (after-midnight arrivals handled). NULL for cancelled.';
ALTER TABLE railway_gold.fact_ticket ALTER COLUMN est_comp_single_min_gbp
  COMMENT 'ESTIMATED Delay Repay on a single-fare basis (lower bound). Not money paid.';
ALTER TABLE railway_gold.fact_ticket ALTER COLUMN est_comp_single_max_gbp
  COMMENT 'ESTIMATED Delay Repay on a single-fare basis (upper bound). Not money paid.';
ALTER TABLE railway_gold.fact_ticket ALTER COLUMN refund_upper_bound_gbp
  COMMENT 'Full price of cancelled tickets = maximum refund exposure. Not refunds paid.';
ALTER TABLE railway_gold.fact_ticket ALTER COLUMN railcard
  COMMENT 'None = no railcard (a real value, not missing).';

-- COMMAND ----------

-- 3) Keys (informational: they document the galaxy  schema; Databricks does not enforce PK/FK)
ALTER TABLE railway_gold.dim_route   ALTER COLUMN route_code SET NOT NULL;
ALTER TABLE railway_gold.dim_route   ADD CONSTRAINT pk_dim_route PRIMARY KEY (route_code);
ALTER TABLE railway_gold.dim_station ALTER COLUMN station_code SET NOT NULL;
ALTER TABLE railway_gold.dim_station ADD CONSTRAINT pk_dim_station PRIMARY KEY (station_code);
ALTER TABLE railway_gold.dim_date    ALTER COLUMN calendar_date SET NOT NULL;
ALTER TABLE railway_gold.dim_date    ADD CONSTRAINT pk_dim_date PRIMARY KEY (calendar_date);
ALTER TABLE railway_gold.dim_slot    ALTER COLUMN slot_key SET NOT NULL;
ALTER TABLE railway_gold.dim_slot    ADD CONSTRAINT pk_dim_slot PRIMARY KEY (slot_key);
ALTER TABLE railway_gold.fact_train  ALTER COLUMN train_key SET NOT NULL;
ALTER TABLE railway_gold.fact_train  ADD CONSTRAINT pk_fact_train PRIMARY KEY (train_key);
ALTER TABLE railway_gold.fact_ticket ALTER COLUMN transaction_id SET NOT NULL;
ALTER TABLE railway_gold.fact_ticket ADD CONSTRAINT pk_fact_ticket PRIMARY KEY (transaction_id);

ALTER TABLE railway_gold.fact_ticket ADD CONSTRAINT fk_ticket_route
  FOREIGN KEY (route_code) REFERENCES railway_gold.dim_route;
ALTER TABLE railway_gold.fact_ticket ADD CONSTRAINT fk_ticket_date
  FOREIGN KEY (journey_date) REFERENCES railway_gold.dim_date;
ALTER TABLE railway_gold.fact_ticket ADD CONSTRAINT fk_ticket_slot
  FOREIGN KEY (slot_key) REFERENCES railway_gold.dim_slot;
ALTER TABLE railway_gold.fact_ticket ADD CONSTRAINT fk_ticket_train
  FOREIGN KEY (train_key) REFERENCES railway_gold.fact_train;
ALTER TABLE railway_gold.fact_train  ADD CONSTRAINT fk_train_route
  FOREIGN KEY (route_code) REFERENCES railway_gold.dim_route;
ALTER TABLE railway_gold.fact_train  ADD CONSTRAINT fk_train_date
  FOREIGN KEY (journey_date) REFERENCES railway_gold.dim_date;

-- COMMAND ----------

-- 4) CHECK constraints ARE enforced: a future load that breaks them will fail
ALTER TABLE railway_gold.fact_ticket ADD CONSTRAINT chk_price_positive  CHECK (price_gbp > 0);
ALTER TABLE railway_gold.fact_ticket ADD CONSTRAINT chk_status_allowed
  CHECK (journey_status IN ('On Time', 'Delayed', 'Cancelled'));

-- COMMAND ----------

-- 5) Versioning: every rebuild is a new version of the Delta table
DESCRIBE HISTORY railway_gold.fact_ticket;
-- Time travel: compare the current table with its first version
SELECT 'version 0' AS version, count(*) AS row_count FROM railway_gold.fact_ticket VERSION AS OF 0
UNION ALL
SELECT 'current', count(*) FROM railway_gold.fact_ticket;

-- COMMAND ----------

-- 6) Lineage: open Catalog Explorer > railway_gold > fact_ticket > Lineage tab
--    and take a screenshot for the presentation (bronze -> silver -> gold).
