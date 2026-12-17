# UK Railway Journeys Analysis: Revenue, Delays & Refunds

An end-to-end analytics project on UK rail ticket sales and train disruption (January to April 2024). It takes a flat ticket file, enriches it with official railway evidence, models it in **Databricks** with a **medallion ELT** pipeline, analyses it in **SQL**, tests the findings with a **statistical layer**, and presents everything in a seven-page **Power BI** dashboard.

> DEPI Graduation Project, Data Analysis track. Team **OMNI** (Omnipotence). December 2026.

---

## 1. The business problem

A railway operator holds one row per ticket sold. Management needs to know:

1. Which routes and departure times fail most often?
2. How much revenue sits on disrupted journeys?
3. Do passengers claim the compensation they are entitled to?
4. When do customers buy tickets, and what do they buy?
5. Which of these patterns are statistically real, and which are only noise?

The source data cannot answer these on its own. It has **no train identifier, no operator, no compensation rules**, and its station names are free text. This project connects each ticket to the real railway of early 2024, models it so that **trains** (not only tickets) can be counted, and turns the result into decisions.

**Stakeholders:** operations managers, sales and revenue teams, customer service, senior management.

**Source data:** 31,653 tickets, 1 January to 30 April 2024, 18 columns, 12 departure stations and 32 arrival names forming 64 routes. Prices are in GBP (total £741,921).

---

## 2. Headline findings

| # | Finding | Evidence |
| --- | --- | --- |
| 1 | The network looks healthy, but revenue is exposed | 90.68% of train runs are on time, yet disrupted journeys carry £172,270, which is 23.2% of £741,921 |
| 2 | Tickets and trains tell different stories | 9.32% of train runs are disrupted but 13.18% of tickets are, because a disrupted run carries more passengers (2.16 tickets per delayed run and 2.38 per cancelled run, against 1.53 per on-time run) |
| 3 | Disruption is a route problem | 6 of 64 routes disrupt more than half of their runs and 14 were never disrupted. Liverpool Lime Street to London Euston holds £92,304 (53.6%) of all disrupted revenue, with 223 of its 363 runs disrupted (61.4%) |
| 4 | The hour matters, the weekday does not | Average disruption by weekday ranges only from 8.8% to 10.0%, but by hour from 2.0% to 27.0%. 24 of 576 timetable slots account for 50.2% of disrupted runs |
| 5 | Most estimated Delay Repay entitlements go unclaimed | 1,486 of 1,768 entitled tickets (84.0%) have no refund request. Estimated maximum value £42,305 (**an estimate, not money owed**) |
| 6 | Customers book late and First Class over-earns | About 88% of tickets are bought one day or less before travel. First Class is about 10% of tickets and 20% of revenue |
| 7 | Significant is not the same as important | Cancelled journeys get more refund requests than delayed ones (30.4% vs 23.8%), and the difference is statistically real, but its effect size is negligible (Cramér's V = 0.074). Delay cause, on the other hand, has a medium effect on delay length (ε² = 0.118) |

All compensation figures are **estimates** based on ticket price and published operator schemes. They are never presented as money paid.

---

## 3. Architecture: medallion ELT

The data is **extracted** from the cleaned files, **loaded** into Databricks as-is, and **transformed inside Databricks**. This is ELT rather than ETL: the only transformation before loading is the Python cleaning step.

```mermaid
flowchart LR
    A[Original ticket data] --> B[Python cleaning]
    B --> C[Enrichment workbook]
    C --> D[(Bronze<br/>raw, all STRING)]
    D --> E[(Silver<br/>typed + business rules)]
    E --> F[(Gold<br/>galaxy schema + KPI views)]
    F --> G[Power BI<br/>DAX + dashboard]
    F --> H[SQL analysis<br/>views + OLAP operations]
    F --> I[Statistical layer<br/>Power Query M]
    I --> G
```

| Layer | What it holds | Rule | Quality gate |
| --- | --- | --- | --- |
| **Bronze** | 11 tables, exactly as loaded. Every column is `STRING` | Never modified | 3 load checks |
| **Silver** | 11 typed tables plus calculated columns (delay minutes, flags, booking lead time) | Business logic is written once, here | `silver_dq`: 28 checks |
| **Gold** | Galaxy schema, KPI views, documentation | The only layer Power BI reads | `dq_gold`: 26 checks |

**Why this design**

- **Traceability.** If a dashboard number looks wrong, compare Gold, then Silver, then Bronze to find where it changed.
- **One definition per metric.** "Delayed", "disrupted" and "refund requested" are defined once and reused everywhere.
- **Repeatable.** Every table is built with `CREATE OR REPLACE`, so a re-run never duplicates rows.
- **Honest scope.** The dataset is small (31,653 tickets). The value of Databricks here is consistency, saved tests and history, not scale.

---

## 4. Data enrichment

The ticket file was connected to official railway evidence without ever adding or changing a ticket. The original file was fingerprinted with SHA-256 before and after every build.

| Added | Source |
| --- | --- |
| Station codes and coordinates | ORR Table 6329 |
| Station usage | ORR Table 1410 (April 2023 to March 2024) |
| Routes, direct versus connection, operators | National Rail Timetable, 10 December 2023 to 1 June 2024 |
| Operator compensation schemes | ORR delay-compensation factsheet (scheme at 31 March 2024) |
| Delay Repay tiers | Operator Delay Repay pages |
| Refund rules | ORR press release, 28 March 2024 |

**Result:** 64 routes checked against the timetable (46 Direct Service, 18 Connection Required), 31 stations, 14 operators, 576 timetable slots, 19,871 derived train runs, and 159 of 159 validation checks passed.

**Decisions worth noting**

- Wikipedia was tested as a first source and **rejected as evidence** (secondary source, describes today's services, not early 2024).
- The two ambiguous destinations, Wakefield and Warrington, were **left unidentified** (placeholder keys `WAKX` and `WARX`) rather than guessed.
- Weather, strikes and events were reviewed and **not used** as explanations, because the data does not support a link.

---

## 5. Data model (Gold)

A galaxy schema (also called a fact constellation): two fact tables that share the same dimensions, because the source grain is a **ticket** but operational questions are about **train runs**.

```mermaid
erDiagram
    dim_route ||--o{ fact_ticket : route_code
    dim_route ||--o{ fact_train : route_code
    dim_slot ||--o{ fact_ticket : slot_key
    dim_slot ||--o{ fact_train : slot_key
    fact_train ||--o{ fact_ticket : train_key
    dim_date ||--o{ fact_ticket : journey_date
    dim_station ||--o{ dim_route : station_code
    dim_route ||--o{ bridge_route_operator : route_code
    dim_operator ||--o{ bridge_route_operator : operator
```

| Table | Grain (one row is...) | Rows |
| --- | --- | --- |
| `fact_ticket` | one ticket | 31,653 |
| `fact_train` | one train run (journey date + route + departure time) | 19,871 |
| `dim_route` | one route | 64 |
| `dim_station` | one station | 31 |
| `dim_slot` | one departure slot | 576 |
| `dim_date` | one day | 152 |
| `dim_operator` | one operator | 14 |
| `bridge_route_operator` | one route-operator pair (Direct Service routes) | 80 |

**What "train run" means.** The source has no train number, so a run is defined as one scheduled departure: journey date, route and departure time. It is the unit that is delayed or cancelled. This is a derived definition, supported by a consistency check: every ticket on the same run has the same status and the same delay reason.

Full details: [`3_OLAP_Model_README.md`](docs/images/3_OLAP_Model_README%20%281%29.md).

---

## 6. Data quality

Three independent gates, each with expected versus actual values and a stored result.

| Gate | Checks | Covers |
| --- | --- | --- |
| Enrichment workbook | 159 | structure, unique keys, relationships, reconciliation of tickets, revenue, refunds and trains, independent recalculation of every compensation estimate |
| Silver (`silver_dq`) | 28 | row counts, parsing failures, totals, business rules, delay-reason consistency |
| Gold (`dq_gold`) | 26 | joins did not multiply rows, one status per train run, trains match the enrichment, no orphan keys, special cases, compensation totals |

Key business rules protected by these checks: cancelled journeys have a `NULL` delay (not 0), the railcard value `None` is a real value (not missing), and journeys arriving after midnight are handled correctly.

---

## 7. SQL analysis

Ten business questions answered as saved views (`notebooks/analysis/ANALYSIS_1_views.sql`):

| Q | Question |
| --- | --- |
| 1 | Which denominator tells the truth, tickets or trains? |
| 2 | Are disrupted trains busier? |
| 3 | Which timetable slots create most of the disruption (Pareto)? |
| 4 | Is disruption persistent (longest run of consecutive disrupted days)? |
| 5 | Where is revenue exposed? |
| 6 | The compensation gap: who was entitled but did not ask? |
| 7 | Fare-rule audit: how much cheaper is a railcard or an Advance ticket? |
| 8 | When do people buy (booking lead time by ticket type and channel)? |
| 9 | Who asks for refunds? |
| 10 | Route scorecard: where should management act first? |

`ANALYSIS_2_olap_operations.sql` demonstrates **roll-up, drill-down, slice, dice, pivot and cube** on the galaxy schema. `ANALYSIS_3_insight_evidence.sql` holds the exact query behind every insight. Techniques used include window functions, a gaps-and-islands streak calculation, a cumulative Pareto share and `percentile_cont`.

---

## 8. Statistical evidence

A dedicated statistical layer answers one question the other pages cannot: **is a pattern real, and does it matter?** "Significant" only says a pattern is unlikely to be chance. The **effect size** says whether it is big enough to act on. Every test below reports both.

All tests run on the full January to April 2024 dataset (31,653 tickets, 19,871 trains).

| # | Test | Question | Result | Verdict |
| --- | --- | --- | --- | --- |
| 1 | **Kruskal-Wallis** | Does delay length depend on the cause? (1,062 delayed trains) | H = 125.63, ε² = 0.118 | **Medium** effect. The cause explains about 12% of the variation in delay length |
| 2 | **Chi-square**, all tickets | Is refund status linked to journey status? | χ² = 7,766.09, Cramér's V = 0.495 | **Moderate** to strong, but only because on-time journeys never get refunds (0 of 27,481). The test confirms a rule, not behaviour |
| 3 | **Chi-square**, disrupted only | Do cancelled and delayed journeys differ in refund requests? | χ² = 22.96, Cramér's V = 0.074 (n = 4,172) | **Negligible**. Cancelled 30.4% (572 of 1,880) vs delayed 23.8% (546 of 2,292): real, but small |
| 4 | **z-test** (two proportions) | Do online and station buyers request refunds at different rates? | Online 28.62% vs Station 25.85%, +2.77 points, z = 1.92 | **Not significant** (needs \|z\| above 1.96). The 95% interval (-0.09 to +5.63) crosses zero, so the result is inconclusive, not "no difference" |

**Price outliers.** The IQR rule, applied inside each ticket class and fare type, flags 3,210 tickets (10.14%), all unusually high and none unusually low. They sit on routes about twice as long (258 to 276 km against 104 to 141 km for normal tickets), so they are genuine long-route fares, not errors, and they stay in the analysis.

**Delay causes.** Weather is the most frequent cause (280 delayed trains, average 35 minutes) but Signal failure delays passengers longest (217 trains, average 61.1 minutes). The most common cause is not the most severe one.

| Cause | Delayed trains | Average delay (min) |
| --- | --- | --- |
| Weather | 280 | 35.0 |
| Technical Issue | 268 | 20.9 |
| Staff Shortage | 245 | 42.1 |
| Signal failure | 217 | 61.1 |
| Traffic | 52 | 20.4 |

**How to read the effect sizes**

| Effect size ε² (Kruskal-Wallis) | | Cramér's V (Chi-square) | |
| --- | --- | --- | --- |
| under 0.01 | Negligible | under 0.1 | Negligible |
| under 0.08 | Small | under 0.3 | Weak |
| under 0.26 | Medium | under 0.5 | Moderate |
| 0.26 and above | Large | 0.5 and above | Strong |

**Why four tools were used**

| Tool | Used for | Why this tool |
| --- | --- | --- |
| **Power Query (M)** | Outlier flag (`fnFlagOutliers`), the four tests, the summary table (`stg_test_summary`) | Results must be fixed and computed once per refresh on the whole dataset. In DAX they would change with every slicer, and a test on a few dozen filtered rows is meaningless. M also keeps everything in one refresh chain without touching the shared Gold schema |
| **DAX** | Outlier count and %, the SVG measure | Numbers that must respond to filters. DAX counts the fixed flag produced in M, so the definition never moves |
| **SVG (inside DAX)** | Effect-size meters and the confidence-interval line in the scorecard table | A table cannot draw magnitude. One SVG image per row shows strength and uncertainty without a custom visual |
| **Python** | Refund rate chart with 95% Wilson confidence intervals | The Wilson interval is not a built-in Power BI calculation. Python computes it from the counts and draws it in one chart, with the counts as labels |

Because the results are fixed, the Statistical Evidence page has **no slicers**.

Full details: `UK_Railway_Statistical_Evidence_Guide.pdf` and `statistics_M_queries.md`.

---

## 9. Power BI dashboard

Seven pages with a left navigation menu and drill-through from any route to the Route Profile page. Each page title states a finding, and each visual supplies evidence for it.

| Page | Headline |
| --- | --- |
| 1. Network at a Glance | 9 in 10 trains run on time, but disrupted journeys carry 23% of revenue |
| 2. Where It Breaks | Disruption is a route problem, not a network problem |
| 3. When & Why | Half of all disruption sits in just 24 timetable slots |
| 4. Money at Risk | 84% of eligible tickets have no compensation claim (estimate) |
| 5. Customers & Tickets | Most passengers book within a day, and First Class earns twice its share |
| 6. Route Profile | Drill-through page with a dynamic title per route |
| 7. Statistical Evidence | Significant is not the same as important: four tests, four different verdicts |

**DAX highlights**

- `DIVIDE()` everywhere, so empty denominators never produce errors.
- A fixed network benchmark built with `REMOVEFILTERS`, versus slicer-aware comparisons with `ALLSELECTED`.
- A Pareto measure with a deterministic tie-break, so cumulative totals are stable.
- An inactive purchase-date relationship activated per measure with `USERELATIONSHIP`.
- Colour driven by DAX measures, so highlights stay correct when slicers change.
- A what-if parameter for the compensation scenario (a scenario, not a forecast).
- An SVG measure (`Effect Visual`) that draws effect-size meters and a confidence-interval line inside a table.

**Design system:** charcoal background, one coral accent for "worse than the network", stone grey for normal, and a dashed network-average line wherever a rate is compared.

### Screenshots

| Page 1 | Page 2 | Page 3 |
| --- | --- | --- |
| ![Network at a Glance](docs/images/page1_network_at_a_glance.jpg) | ![Where It Breaks](docs/images/page2_where_it_breaks.jpg) | ![When and Why](docs/images/page3_when_and_why.jpg) |

| Page 4 | Page 5 | Page 6 |
| --- | --- | --- |
| ![Money at Risk](docs/images/page4_money_at_risk.jpg) | ![Customers and Tickets](docs/images/page5_customers_and_tickets.jpg) | ![Route Profile](docs/images/page6_route_profile.jpg) |

| Page 7 |
| --- |
| ![Statistical Evidence](docs/images/page%207%20statistical%20analysis%20.jpeg) |

---

## 10. What is in this repository

| Group | Contents |
| --- | --- |
| **Planning** (`1_Planning/`) | Project proposal, success KPIs, timeline, risk assessment, task assignment and roles |
| **Project documents** | Literature review, requirements gathering, system analysis and design |
| **Cleaning** | Python cleaning notebook (`.ipynb`), the cleaned Excel workbook, and the cleaning documentation (PDF) |
| **Enrichment** | Data enrichment summary (PDF) |
| **ELT: Bronze and Silver** | `ELT_1_setup`, `ELT_2_bronze`, `ELT_3_silver`, `ELT_4_silver_checks` (SQL), and the ELT documentation (PDF) |
| **OLAP: Gold layer** | `MODEL_1_gold_Galaxy_schema` to `MODEL_5_powerbi_handover` (SQL), and [`3_OLAP_Model_README.md`](docs/images/3_OLAP_Model_README%20%281%29.md) |
| **Gold tables (data)** | A zip file with the 8 exported Gold tables as CSV. Download and unzip it |
| **SQL analysis** | `ANALYSIS_1_views`, `ANALYSIS_2_olap_operations`, `ANALYSIS_3_insight_evidence` (SQL), and the SQL insights and OLAP documentation (PDF) |
| **Statistical analysis** | `statistics_M_queries.md` (the Power Query M code for the outlier flag and the four tests) and `UK_Railway_Statistical_Evidence_Guide.pdf` |
| **Dashboard** | The Power BI file (`.pbix`), the DAX and dashboard documentation (PDF), the impact analysis and route profile (PDF), and the infographic |
| **Screenshots** | `docs/images/` (used in this README) |

---

## 11. How to reproduce

1. Run the cleaning notebook to produce the cleaned workbook.
2. In Databricks, upload the cleaned files to a volume and run `ELT_1` to `ELT_4` (setup, Bronze, Silver, Silver checks). Expect **28 of 28 checks PASS**.
3. Run `MODEL_1` to `MODEL_5` (Gold tables, 26 checks, KPI views, documentation, Power BI hand-over). Expect **26 of 26 checks PASS**.
4. Run `ANALYSIS_1` to `ANALYSIS_3` for the SQL analysis.
5. Open the `.pbix` file and connect it to the Gold tables.
6. Refresh the model. The statistical queries (outlier flag, the four tests and `stg_test_summary`) run in Power Query as part of the same refresh, using the code in `statistics_M_queries.md`.

Every table is built with `CREATE OR REPLACE`, so any notebook can be re-run safely.

---

## 12. Limitations

- **The dataset behaves like simulated data** (fixed schedules per route, formula-based prices), according to the team's own audit. Findings describe this dataset, not the real network's 2024 performance.
- **Compensation values are estimates** based on ticket price and published schemes. They are not money paid.
- **Two stations are unidentified** (`WAKX`, `WARX`, 30 tickets), so they have no coordinates, operator or usage data. They stay in all general analysis.
- **Operators:** 19 route-operator records are *Not Confirmed* (not verified, which is different from "did not run").
- **Timetable gap:** 17 Manchester Piccadilly to Leeds tickets fall on dates with no published direct train.
- **Time alignment:** station attributes are as at March 2026, while Delay Repay percentages come from pages read in November 2026.
- **Distances** in the route table are straight-line, not rail distances.
- A **train run** is a derived definition (date, route, departure time), not an identifier from the source.
- **Association, not causation.** Every statistical test shows a link between variables. None proves that one thing causes another.
- **Four months of data only.** January to April 2024 cannot show annual seasonality.
- **Rules shape some results.** On-time journeys never get refunds, so the all-tickets Chi-square mostly confirms a rule. The online versus station z-test is borderline, and some trains are marked delayed with 0 minutes (a data-quality note).
- The Kruskal-Wallis test says the delay causes differ, but not **which pairs** of causes differ.

---

## 13. Team and roles

Team **OMNI** (Omnipotence).

| Role | Contributor |
| --- | --- |
| Data cleaning (Python) | Mostafa Elsayed |
| Data enrichment | Omar Saad Wahba |
| ELT: Bronze and Silver (Databricks) | Omar Saad Wahba |
| Statistical analysis | Omar Saad Wahba |
| OLAP model: Gold layer (Databricks) | Nada Elsayed |
| SQL analysis | Habiba Eslam |
| DAX, dashboard design and pages 1 to 3 | Saja Ahmed Saeed |
| Dashboard pages 4 to 6 (impact analysis, route profile) | Jana Mohamed |

---

## 14. Tech stack

**Python / Pandas** (cleaning, and the confidence-interval chart in the dashboard) · **Databricks SQL and Delta tables** (Bronze, Silver, Gold) · **Power Query (M)** (statistical tests) · **Power BI and DAX** (model, measures, SVG visuals, dashboard) · **Figma** (dashboard design) · **Git and GitHub** (version control)
