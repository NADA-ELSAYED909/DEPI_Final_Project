# UK Railway Analytics: OLAP Model (Gold Layer)

Documentation for the Gold layer of the *UK Railway Journeys Analysis: Revenue, Delays & Refunds* project, built in Databricks SQL. This layer is the OLAP model (a galaxy schema: two fact tables sharing the same dimensions) that Power BI reads from.

## 1. Purpose

The Silver layer is clean, but it is still organised around the source data: one row per ticket, plus separate enrichment tables. This Gold layer reorganises it for analysis:

- one **fact table per question type** (tickets for passenger and revenue questions, trains for operational questions);
- shared **dimensions** for filtering (route, station, slot, date, operator);
- tests, official KPI definitions and documentation, so every tool reads the same numbers.

## 2. Pipeline position

```
Bronze (raw)  →  Silver (cleaned + enrichment)  →  Gold (galaxy schema)  →  Power BI
                 ETL notebooks                      MODEL_1 … MODEL_5
```

Input: the Silver tables `tickets`, `ticket_links`, `routes`, `ticket_compensation`, `stations`, `calendar`, `route_operators` and the enrichment reference tables (`trains_ref`, `timetable_slots_ref`).

## 3. Model

```mermaid
erDiagram
    dim_route ||--o{ fact_ticket : route_code
    dim_route ||--o{ fact_train : route_code
    dim_slot ||--o{ fact_ticket : slot_key
    dim_slot ||--o{ fact_train : slot_key
    fact_train ||--o{ fact_ticket : train_key
    dim_date ||--o{ fact_ticket : journey_date
    dim_station ||--o{ dim_route : departure_station_code
    dim_station ||--o{ dim_route : arrival_station_code
    dim_route ||--o{ bridge_route_operator : route_code
    dim_operator ||--o{ bridge_route_operator : operator
```

| Table | Type | Grain (one row = …) | Rows |
| --- | --- | --- | --- |
| `fact_ticket` | Fact | one ticket (`transaction_id`) | 31,653 |
| `fact_train` | Fact | one train run (`train_key` = journey date + route + departure time) | 19,871 |
| `dim_route` | Dimension | one route (`route_code`) | 64 |
| `dim_station` | Dimension | one station (`station_code`) | 31 |
| `dim_slot` | Dimension | one departure slot (`slot_key`) | 576 |
| `dim_date` | Dimension | one calendar day | 152 |
| `dim_operator` | Dimension | one operator | 14 |
| `bridge_route_operator` | Bridge | one route–operator pair | 80 (46 Direct Service routes) |

Row counts were checked against the exported Gold tables.

### Why two fact tables

A disrupted train carries on average **2.25 tickets**, an on-time train **1.53**. Counting tickets overstates how many *trains* were affected, so passenger-level and operations-level questions use different grains. Totals reconcile: 19,871 trains, 31,653 tickets, £741,921 revenue in both.

### Why a bridge table

A route can be served by more than one operator. Putting the operator on the fact table would duplicate tickets (and revenue) on those routes. Standard analysis uses `main_operator` from `dim_route`; the bridge answers "which operators serve this route?".

### Design notes

- `dim_station.is_mappable` is 0 for `WAKX` and `WARX` (temporary keys for unidentified stations, no coordinates). Filter map visuals on `is_mappable = 1`.
- `dim_date` must be marked as a Date table in Power BI.
- Compensation columns (`est_comp_single_min_gbp`, `est_comp_single_max_gbp`, `refund_upper_bound_gbp`) are **estimates** based on ticket price and scheme rules, not money paid.

## 4. Notebooks

Run in order. Each uses the `railway_gold` schema.

| # | Notebook | What it does |
| --- | --- | --- |
| 1 | `MODEL_1_gold_Galaxy_schema` | Builds the fact tables, dimensions and bridge from Silver; ends with a row-count check |
| 2 | `MODEL_2_gold_checks` | Builds `railway_gold.dq_gold`: 26 automated checks with expected vs actual and PASS/FAIL |
| 3 | `MODEL_3_kpi_reference` | Creates `v_kpi_reference` (ticket level) and `v_kpi_reference_trains` (train level) |
| 4 | `MODEL_4_document_keys` | Table and column comments, key and CHECK constraints, `DESCRIBE HISTORY`, time-travel comparison |
| 5 | `MODEL_5_powerbi_handover` | Connection test table for Power BI, with a CSV export as fallback |

All table builds use `CREATE OR REPLACE TABLE … AS SELECT`, so the notebooks can be re-run safely. Re-run MODEL_4 after every rebuild of Gold.

## 5. Data quality checks (`dq_gold`)

| Area | Checks | Protects against |
| --- | --- | --- |
| Volume | 1–2 | Joins multiplying rows or changing revenue (expected 31,653 rows, £741,921) |
| Trains | 3–6 | A train with several statuses or reasons; wrong train counts |
| Enrichment match | 7–10 | Rebuilt trains/slots differing from the enrichment source |
| Model | 11–19 | Tickets without a route or date; routes without stations |
| Special cases | 20–22 | Unexpected change in special-case counts (`WAKX`/`WARX`, Connection Required routes) |
| Compensation | 23–26 | Changes in estimated compensation totals |

Each row stores `check_id`, `area`, `check_name`, `expected`, `actual`, `status`, `note` and `checked_at`. "Reverse" checks (expected 0) use `LEFT JOIN … WHERE … IS NULL` to find orphan keys.

```sql
SELECT status, count(*) AS checks FROM railway_gold.dq_gold GROUP BY status;
```

## 6. KPI definitions

Defined once in `v_kpi_reference` (denominator: all tickets) and `v_kpi_reference_trains` (denominator: all trains).

| KPI | Definition | Tickets | Trains |
| --- | --- | --- | --- |
| Volume | `count(*)` | 31,653 | 19,871 |
| Revenue | `sum(price_gbp)` | £741,921 | £741,921 |
| On-time % | `100 * sum(is_on_time) / count(*)` | 86.82 | 90.68 |
| Delayed % | `100 * sum(is_delayed) / count(*)` | 7.24 | n/a |
| Cancelled % | `100 * sum(is_cancelled) / count(*)` | 5.94 | n/a |
| Avg delay (min) | `avg(delay_minutes)` over delayed rows only | 42.2 | 37.7 |
| Refund rate, of disrupted | `100 * sum(is_refund_requested) / sum(is_disrupted)` | 26.80 | n/a |
| Refund rate, of all | `100 * sum(is_refund_requested) / count(*)` | 3.53 | n/a |

Values were recomputed from the exported Gold tables. State the denominator whenever a refund rate is quoted. The two figures answer different questions.

## 7. Constraints and history

- `PRIMARY KEY` / `FOREIGN KEY` declarations document relationships; **Databricks does not enforce them**. Integrity is protected by the `dq_gold` checks.
- `CHECK` constraints are enforced.
- Every rebuild creates a new Delta version. `DESCRIBE HISTORY railway_gold.fact_ticket` lists them, and `VERSION AS OF 0` compares the current table with the first build.
- Lineage is generated automatically by Databricks from executed queries.

## 8. Limitations

- Compensation figures are estimates, not paid amounts.
- `WAKX` and `WARX` have no coordinates and cannot be mapped.
- Straight-line route distances (`straight_line_distance_km`) are not rail-route distances.
- The bridge covers the 46 Direct Service routes only. The 18 Connection Required routes involve a change of train and have no single operator, so they have no bridge rows.
- The dataset covers January to April 2024 and is small (31,653 tickets), so the value of this layer is consistency and traceability, not scale.

## 9. Repository layout (suggested)

```
/gold
  MODEL_1_gold_Galaxy_schema.sql
  MODEL_2_gold_checks.sql
  MODEL_3_kpi_reference.sql
  MODEL_4_document_keys.sql
  MODEL_5_powerbi_handover.sql
  README.md
```
