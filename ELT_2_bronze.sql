-- Databricks notebook source
-- =====================================================================
-- ELT_2_bronze.sql | loads the 11 CSV files exactly as they are (all STRING)
-- Who    : Person 1 (ELT)
-- Goal   : one Bronze table per CSV file, nothing fixed or changed
-- Before : ELT_1 ran + the 11 CSV files uploaded to raw_files/v1_clean
-- Expect : CHECK 1 all OK, CHECK 3 = 0
-- =====================================================================

-- COMMAND ----------

-- Rule: Bronze never fixes anything. It is the receipt of what we received.
USE CATALOG workspace;

CREATE OR REPLACE TABLE railway_bronze.tickets AS
SELECT *, current_timestamp() AS _ingested_at, _metadata.file_path AS _source_file
FROM read_files('/Volumes/workspace/railway_bronze/raw_files/v1_clean/tickets.csv',
                format => 'csv', header => true, inferColumnTypes => false);

CREATE OR REPLACE TABLE railway_bronze.ticket_links AS
SELECT *, current_timestamp() AS _ingested_at, _metadata.file_path AS _source_file
FROM read_files('/Volumes/workspace/railway_bronze/raw_files/v1_clean/ticket_links.csv',
                format => 'csv', header => true, inferColumnTypes => false);

CREATE OR REPLACE TABLE railway_bronze.ticket_compensation AS
SELECT *, current_timestamp() AS _ingested_at, _metadata.file_path AS _source_file
FROM read_files('/Volumes/workspace/railway_bronze/raw_files/v1_clean/ticket_compensation.csv',
                format => 'csv', header => true, inferColumnTypes => false);

CREATE OR REPLACE TABLE railway_bronze.trains AS
SELECT *, current_timestamp() AS _ingested_at, _metadata.file_path AS _source_file
FROM read_files('/Volumes/workspace/railway_bronze/raw_files/v1_clean/trains.csv',
                format => 'csv', header => true, inferColumnTypes => false);

CREATE OR REPLACE TABLE railway_bronze.timetable_slots AS
SELECT *, current_timestamp() AS _ingested_at, _metadata.file_path AS _source_file
FROM read_files('/Volumes/workspace/railway_bronze/raw_files/v1_clean/timetable_slots.csv',
                format => 'csv', header => true, inferColumnTypes => false);

CREATE OR REPLACE TABLE railway_bronze.routes AS
SELECT *, current_timestamp() AS _ingested_at, _metadata.file_path AS _source_file
FROM read_files('/Volumes/workspace/railway_bronze/raw_files/v1_clean/routes.csv',
                format => 'csv', header => true, inferColumnTypes => false);

CREATE OR REPLACE TABLE railway_bronze.route_operators AS
SELECT *, current_timestamp() AS _ingested_at, _metadata.file_path AS _source_file
FROM read_files('/Volumes/workspace/railway_bronze/raw_files/v1_clean/route_operators.csv',
                format => 'csv', header => true, inferColumnTypes => false);

CREATE OR REPLACE TABLE railway_bronze.operators AS
SELECT *, current_timestamp() AS _ingested_at, _metadata.file_path AS _source_file
FROM read_files('/Volumes/workspace/railway_bronze/raw_files/v1_clean/operators.csv',
                format => 'csv', header => true, inferColumnTypes => false);

CREATE OR REPLACE TABLE railway_bronze.stations AS
SELECT *, current_timestamp() AS _ingested_at, _metadata.file_path AS _source_file
FROM read_files('/Volumes/workspace/railway_bronze/raw_files/v1_clean/stations.csv',
                format => 'csv', header => true, inferColumnTypes => false);

CREATE OR REPLACE TABLE railway_bronze.station_map AS
SELECT *, current_timestamp() AS _ingested_at, _metadata.file_path AS _source_file
FROM read_files('/Volumes/workspace/railway_bronze/raw_files/v1_clean/station_map.csv',
                format => 'csv', header => true, inferColumnTypes => false);

CREATE OR REPLACE TABLE railway_bronze.calendar AS
SELECT *, current_timestamp() AS _ingested_at, _metadata.file_path AS _source_file
FROM read_files('/Volumes/workspace/railway_bronze/raw_files/v1_clean/calendar.csv',
                format => 'csv', header => true, inferColumnTypes => false);

-- COMMAND ----------

-- CHECK 1: row counts (every line must say OK)
SELECT table_name, row_count, expected,
       CASE WHEN row_count = expected THEN 'OK' ELSE 'CHECK' END AS status
FROM (
            SELECT 'tickets'             AS table_name, count(*) AS row_count, 31653 AS expected FROM railway_bronze.tickets
  UNION ALL SELECT 'ticket_links',        count(*), 31653 FROM railway_bronze.ticket_links
  UNION ALL SELECT 'ticket_compensation', count(*), 31653 FROM railway_bronze.ticket_compensation
  UNION ALL SELECT 'trains',              count(*), 19871 FROM railway_bronze.trains
  UNION ALL SELECT 'timetable_slots',     count(*),   576 FROM railway_bronze.timetable_slots
  UNION ALL SELECT 'routes',              count(*),    64 FROM railway_bronze.routes
  UNION ALL SELECT 'route_operators',     count(*),    80 FROM railway_bronze.route_operators
  UNION ALL SELECT 'operators',           count(*),    14 FROM railway_bronze.operators
  UNION ALL SELECT 'stations',            count(*),    31 FROM railway_bronze.stations
  UNION ALL SELECT 'station_map',         count(*),    32 FROM railway_bronze.station_map
  UNION ALL SELECT 'calendar',            count(*),   152 FROM railway_bronze.calendar
) AS c;

-- COMMAND ----------

-- CHECK 2: every original column should be STRING (+ _rescued_data, _ingested_at, _source_file)
DESCRIBE TABLE railway_bronze.tickets;

-- COMMAND ----------

-- CHECK 3: rows the reader could not fit into the columns (expected 0)
SELECT count(*) AS rescued_rows FROM railway_bronze.tickets WHERE _rescued_data IS NOT NULL;
