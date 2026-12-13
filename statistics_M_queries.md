# UK Railway Journeys: Statistical Layer (Power Query M)

All statistical checks for the Power BI report are computed once in **Power Query (M)** at refresh time, on the full Jan-Apr 2024 dataset. They do not change with slicers. DAX sits on top of them for numbers that must respond to filters.

**Source:** Databricks, `workspace.railway_gold` (`fact_ticket`, `fact_train`, `dim_route`).
**Model facts:** 31,653 tickets, 19,871 trains.

> Connection details (workspace host and SQL warehouse path) are replaced with placeholders. Use your own values.

## Contents and build order

| # | Query | Type | Source | Output |
|---|---|---|---|---|
| 0 | `fnFlagOutliers` | Function | none (takes a table and a column) | Adds an IQR outlier flag column |
| 1 | `fact_ticket` (modified) | Table | Databricks `fact_ticket` | Adds `Ticket Price_outlier_flag` |
| 2 | `stg_outlier_vs_route` | Table | `fact_ticket` + `dim_route` | Are flagged prices on longer routes? |
| 3 | `stg_kruskal_delay` | Table (1 row) | `fact_train` | Kruskal-Wallis test |
| 4 | `stg_chisq_refund` | Table (1 row) | `fact_ticket` | Chi-square and Cramer's V (all tickets) |
| 5 | `stg_chisq_refund_disrupted` | Table (1 row) | `fact_ticket` | Chi-square and Cramer's V (disrupted only) |
| 6 | `stg_ztest_purchase` | Table (1 row) | `fact_ticket` | Two-proportion z-test |
| 7 | `stg_test_summary` | Table (4 rows) | queries 3 to 6 | One summary table for the report page |

Create queries in this order. Query 1 depends on 0, and 7 depends on 3 to 6.

**Load settings:** `fnFlagOutliers` is a function and is never loaded. Every `stg_` table has **Enable load** on, because each one is shown on the report page. They are standalone tables, so do not create relationships for them.

---

## 0. `fnFlagOutliers` (function)

**Purpose.** Reusable function that flags every value of a numeric column as `Normal`, `High Outlier` or `Low Outlier`, using the IQR rule.

**How it works.**
1. Removes nulls and computes Q1 and Q3 with `PercentileMode.ExcelInc` (the same method as pandas).
2. IQR = Q3 - Q1. Lower bound = Q1 - 1.5 x IQR. Upper bound = Q3 + 1.5 x IQR.
3. Adds a column named `<columnName>_outlier_flag`. No row is removed, so the decision to keep or drop stays with the analyst.

**Why a function.** It runs on any table and any numeric column without repeating code. It is called once per group, so the bounds are computed inside each group.

**Why M and not DAX.** The flag is a fixed row-level column calculated once per refresh. In DAX the definition of "unusual" would move with every slicer.

```m
(tbl as table, columnName as text) as table =>
let
    Values = List.RemoveNulls(Table.Column(tbl, columnName)),
    NewCol = columnName & "_outlier_flag",
    Result =
        if List.Count(Values) = 0 then
            Table.AddColumn(tbl, NewCol, each null, type text)
        else
            let
                Q1 = List.Percentile(Values, 0.25, [PercentileMode = PercentileMode.ExcelInc]),
                Q3 = List.Percentile(Values, 0.75, [PercentileMode = PercentileMode.ExcelInc]),
                IQR = Q3 - Q1,
                Lower = Q1 - 1.5 * IQR,
                Upper = Q3 + 1.5 * IQR
            in
                Table.AddColumn(tbl, NewCol,
                    each
                        let v = Record.Field(_, columnName) in
                        if v = null then null
                        else if v < Lower then "Low Outlier"
                        else if v > Upper then "High Outlier"
                        else "Normal",
                    type text)
in
    Result
```

---

## 1. `fact_ticket` (existing table, two steps added)

**Purpose.** Apply the function to ticket prices so every ticket carries an outlier flag inside the main fact table.

**How it works.**
- `Renamed Columns` was already there: `price_gbp` became `Ticket Price`, and `booking_lead_days` became `Booking Lead Days`.
- `TypedPrice` makes sure the price is numeric.
- `WithFlag` groups tickets by `ticket_class` and `ticket_type`, and calls `fnFlagOutliers` on each group. First Class and Anytime fares are naturally more expensive, so each fare type is compared only with its own peers.

**Result.** New column `Ticket Price_outlier_flag`. **3,210** tickets (10.14% of 31,653) are `High Outlier`, and there are no `Low Outlier` rows. The flag marks distance from peers, not an error.

**Notes.**
- M only reads from Databricks. The flag lives in the Power BI model, not in the gold schema.
- `Table.Group` reorders rows. This has no effect on calculations or relationships.

```m
let
    Source = Databricks.Catalogs("<workspace-host>", "<warehouse-http-path>", [Catalog=null, Database=null, QueryTags=null, EnableAutomaticProxyDiscovery=null, Implementation="2.0", Protocol=null]){[Name="workspace",Kind="Database"]}[Data]{[Name="railway_gold",Kind="Schema"]}[Data]{[Name="fact_ticket",Kind="Table"]}[Data],
    #"Renamed Columns" = Table.RenameColumns(Source,{{"price_gbp", "Ticket Price"}, {"booking_lead_days", "Booking Lead Days"}}),
    TypedPrice = Table.TransformColumnTypes(#"Renamed Columns", {{"Ticket Price", type number}}),
    WithFlag = Table.Combine(
        Table.Group(
            TypedPrice,
            {"ticket_class", "ticket_type"},
            {{"Data", each fnFlagOutliers(_, "Ticket Price"), type table}}
        )[Data]
    )
in
    WithFlag
```

---

## 2. `stg_outlier_vs_route`

**Purpose.** Decide whether flagged prices are data errors or genuine expensive tickets on long routes.

**Source.** A reference to `fact_ticket`, using its `dim_route` record column for route distance and scheduled duration.

**How it works.** Expands `straight_line_distance_km` and `scheduled_duration_min`, then groups by `ticket_class`, `ticket_type` and the outlier flag, and returns ticket count, average price, average distance and average duration.

**Result (12 rows).** In all six class and type groups, `High Outlier` tickets sit on routes of about 258-276 km, against about 104-141 km for `Normal` tickets (roughly twice as long). Flagged prices are genuine long-distance fares, so they stay in the analysis.

**Caveat.** These are group averages. They show that outliers are on longer routes on average, not that every flagged ticket is.

**Why M and not DAX.** It is a one-off validation of the flag on the whole dataset. In DAX it would change with Month and Operator filters.

```m
let
    Source = fact_ticket,
    Slim = Table.SelectColumns(Source,
        {"ticket_class", "ticket_type", "Ticket Price", "Ticket Price_outlier_flag", "dim_route"}),
    Expanded = Table.ExpandRecordColumn(Slim, "dim_route",
        {"straight_line_distance_km", "scheduled_duration_min"}),
    Grouped = Table.Group(Expanded,
        {"ticket_class", "ticket_type", "Ticket Price_outlier_flag"},
        {{"tickets", each Table.RowCount(_), Int64.Type},
         {"avg_price_gbp", each List.Average([Ticket Price]), type number},
         {"avg_distance_km", each List.Average([straight_line_distance_km]), type number},
         {"avg_duration_min", each List.Average([scheduled_duration_min]), type number}}),
    Sorted = Table.Sort(Grouped,
        {{"ticket_class", Order.Ascending}, {"ticket_type", Order.Ascending},
         {"Ticket Price_outlier_flag", Order.Ascending}})
in
    Sorted
```

---

## 3. `stg_kruskal_delay`

**Purpose.** Test whether delay minutes differ by delay reason, and how large the difference is. This separates the most frequent cause from the most severe one.

**Source.** `fact_train`, delayed trains only (`is_delayed = 1`, 1,062 trains).

**Method.** Kruskal-Wallis H test with tie correction, implemented manually: all delays are ranked together (tied values get the average rank), rank sums are computed per reason, and H is compared with the 5% chi-square critical value. Effect size is epsilon squared = H / (N - 1). It is used instead of ANOVA because delay minutes are not normally distributed.

**Result.** H = 125.63, df = 4, critical value 9.488, significant. Epsilon squared = 0.118 (Medium).

**Reading it.** Delay duration differs by cause. Weather is the most frequent cause among delayed trains (280), while Signal failure has the longest average delay (about 61 minutes).

**Caveat.** The test does not say which pairs of reasons differ. That needs a post-hoc test (for example Dunn) or per-reason medians.

**Why M and not DAX.** The test ranks all delayed trains together, once, and the result must stay fixed. A test on a few dozen filtered trips would be meaningless.

```m
let
    Source = Table.SelectColumns(fact_train, {"delay_reason", "delay_minutes", "is_delayed"}),
    Delayed = Table.SelectRows(Source, each [is_delayed] = 1
        and [delay_minutes] <> null and [delay_reason] <> null),
    Slim = Table.SelectColumns(Delayed, {"delay_reason", "delay_minutes"}),
    N = Table.RowCount(Slim),

    Sorted = Table.Buffer(Table.Sort(Slim, {{"delay_minutes", Order.Ascending}})),
    Indexed = Table.AddIndexColumn(Sorted, "pos", 1, 1, Int64.Type),
    Ties = Table.Group(Indexed, {"delay_minutes"},
        {{"avg_rank", each List.Average([pos]), type number},
         {"t", each Table.RowCount(_), Int64.Type}}),
    Ranked = Table.ExpandTableColumn(
        Table.NestedJoin(Indexed, {"delay_minutes"}, Ties, {"delay_minutes"},
            "G", JoinKind.LeftOuter), "G", {"avg_rank"}),

    ByReason = Table.Group(Ranked, {"delay_reason"},
        {{"n", each Table.RowCount(_), Int64.Type},
         {"rank_sum", each List.Sum([avg_rank]), type number}}),
    k = Table.RowCount(ByReason),

    SumTerm = List.Sum(Table.AddColumn(ByReason, "x",
        each Number.Power([rank_sum], 2) / [n], type number)[x]),
    H_raw = 12 / (N * (N + 1)) * SumTerm - 3 * (N + 1),
    TieCorr = 1 - List.Sum(List.Transform(Ties[t], each Number.Power(_, 3) - _))
        / (Number.Power(N, 3) - N),
    H = H_raw / TieCorr,
    df = k - 1,
    Critical = {3.841, 5.991, 7.815, 9.488, 11.070, 12.592, 14.067, 15.507}{df - 1},
    Epsilon2 = H / (N - 1),

    Result = #table(
        type table [Test = text, H = number, df = Int64.Type,
            critical_value_5pct = number, significant = text,
            epsilon_squared = number, strength = text, n_delayed = Int64.Type],
        {{ "Delay minutes across delay reasons",
           Number.Round(H, 2), df, Critical,
           if H > Critical then "Yes" else "No",
           Number.Round(Epsilon2, 3),
           if Epsilon2 < 0.01 then "Negligible"
           else if Epsilon2 < 0.08 then "Small"
           else if Epsilon2 < 0.26 then "Medium"
           else "Large",
           N }})
in
    Result
```

---

## 4. `stg_chisq_refund`

**Purpose.** Test whether refund requests are associated with journey status, and measure how strong the association is.

**Source.** `fact_ticket`, all 31,653 tickets.

**Method.** Chi-square test of independence on journey status x refund requested. The code builds the full grid of status and refund combinations first, so cells with zero tickets are included. Observed counts are compared with expected counts (row total x column total / N). Strength is measured with Cramer's V, because with 31 thousand rows the chi-square test is almost always significant.

**Result.** Chi-square = 7,766.09, df = 2, critical value 5.991, significant. Cramer's V = 0.495 (Moderate). Smallest expected count = 66.4, so the test is valid (the rule is at least 5).

**Reading it.** The link is strong, but it mostly reflects an eligibility rule: on-time journeys have **0 refunds out of 27,481 tickets**. The test confirms the rule rather than revealing passenger behaviour. See query 5 for the version without on-time journeys.

**Caveat.** Association, not causation.

**Why M and not DAX.** One fixed result on the whole dataset, refreshed with the data.

```m
let
    Source = Table.SelectColumns(fact_ticket, {"journey_status", "is_refund_requested"}),
    Clean = Table.SelectRows(Source,
        each [journey_status] <> null and [is_refund_requested] <> null),
    N = Table.RowCount(Clean),

    Statuses = List.Distinct(Clean[journey_status]),
    Refunds = List.Distinct(Clean[is_refund_requested]),
    Grid = Table.FromRecords(List.Combine(List.Transform(Statuses, (s) =>
        List.Transform(Refunds, (r) =>
            [journey_status = s, is_refund_requested = r])))),

    Counts = Table.Group(Clean, {"journey_status", "is_refund_requested"},
        {{"observed", each Table.RowCount(_), Int64.Type}}),
    Joined = Table.NestedJoin(Grid, {"journey_status", "is_refund_requested"},
        Counts, {"journey_status", "is_refund_requested"}, "C", JoinKind.LeftOuter),
    Expanded = Table.ExpandTableColumn(Joined, "C", {"observed"}),
    Filled = Table.Buffer(Table.ReplaceValue(Expanded, null, 0,
        Replacer.ReplaceValue, {"observed"})),

    WithExp = Table.AddColumn(Filled, "expected", each
        List.Sum(Table.SelectRows(Filled, (x) => x[journey_status] = [journey_status])[observed])
        * List.Sum(Table.SelectRows(Filled, (x) => x[is_refund_requested] = [is_refund_requested])[observed])
        / N, type number),
    WithChi = Table.AddColumn(WithExp, "chi_part",
        each Number.Power([observed] - [expected], 2) / [expected], type number),

    ChiSquare = List.Sum(WithChi[chi_part]),
    r = List.Count(Statuses),
    c = List.Count(Refunds),
    df = (r - 1) * (c - 1),
    Critical = {3.841, 5.991, 7.815, 9.488, 11.070, 12.592}{df - 1},
    CramersV = Number.Sqrt(ChiSquare / (N * List.Min({r - 1, c - 1}))),
    MinExp = List.Min(WithExp[expected]),

    Result = #table(
        type table [Test = text, chi_square = number, df = Int64.Type,
            critical_value_5pct = number, significant = text,
            cramers_v = number, strength = text, min_expected = number, n_tickets = Int64.Type],
        {{ "Refund request vs Journey status",
           Number.Round(ChiSquare, 2), df, Critical,
           if ChiSquare > Critical then "Yes" else "No",
           Number.Round(CramersV, 3),
           if CramersV < 0.1 then "Negligible"
           else if CramersV < 0.3 then "Weak"
           else if CramersV < 0.5 then "Moderate"
           else "Strong",
           Number.Round(MinExp, 1), N }})
in
    Result
```

---

## 5. `stg_chisq_refund_disrupted`

**Purpose.** Repeat the refund test inside disrupted journeys only (Delayed and Cancelled), where the outcome is not fixed by a rule. It answers: do cancellations trigger more refund requests than delays?

**Source.** `fact_ticket`, excluding `On Time` (4,172 tickets). The code is identical to query 4 except for the extra filter in `Clean` and the test label.

**Result.** Chi-square = 22.96, df = 1, critical value 3.841, significant. Cramer's V = 0.074 (**Negligible**). Smallest expected count = 503.8.

**Reading it.** Cancelled journeys have a higher refund rate than delayed ones (30.4% vs 23.8%, from 572 of 1,880 and 546 of 2,292). The gap is real but small. Journey status alone explains very little of the refund decision.

```m
let
    Source = Table.SelectColumns(fact_ticket, {"journey_status", "is_refund_requested"}),
    Clean = Table.SelectRows(Source,
        each [journey_status] <> null and [is_refund_requested] <> null
        and [journey_status] <> "On Time"),
    N = Table.RowCount(Clean),

    Statuses = List.Distinct(Clean[journey_status]),
    Refunds = List.Distinct(Clean[is_refund_requested]),
    Grid = Table.FromRecords(List.Combine(List.Transform(Statuses, (s) =>
        List.Transform(Refunds, (r) =>
            [journey_status = s, is_refund_requested = r])))),

    Counts = Table.Group(Clean, {"journey_status", "is_refund_requested"},
        {{"observed", each Table.RowCount(_), Int64.Type}}),
    Joined = Table.NestedJoin(Grid, {"journey_status", "is_refund_requested"},
        Counts, {"journey_status", "is_refund_requested"}, "C", JoinKind.LeftOuter),
    Expanded = Table.ExpandTableColumn(Joined, "C", {"observed"}),
    Filled = Table.Buffer(Table.ReplaceValue(Expanded, null, 0,
        Replacer.ReplaceValue, {"observed"})),

    WithExp = Table.AddColumn(Filled, "expected", each
        List.Sum(Table.SelectRows(Filled, (x) => x[journey_status] = [journey_status])[observed])
        * List.Sum(Table.SelectRows(Filled, (x) => x[is_refund_requested] = [is_refund_requested])[observed])
        / N, type number),
    WithChi = Table.AddColumn(WithExp, "chi_part",
        each Number.Power([observed] - [expected], 2) / [expected], type number),

    ChiSquare = List.Sum(WithChi[chi_part]),
    r = List.Count(Statuses),
    c = List.Count(Refunds),
    df = (r - 1) * (c - 1),
    Critical = {3.841, 5.991, 7.815, 9.488, 11.070, 12.592}{df - 1},
    CramersV = Number.Sqrt(ChiSquare / (N * List.Min({r - 1, c - 1}))),
    MinExp = List.Min(WithExp[expected]),

    Result = #table(
        type table [Test = text, chi_square = number, df = Int64.Type,
            critical_value_5pct = number, significant = text,
            cramers_v = number, strength = text, min_expected = number, n_tickets = Int64.Type],
        {{ "Refund request vs Journey status (disrupted only)",
           Number.Round(ChiSquare, 2), df, Critical,
           if ChiSquare > Critical then "Yes" else "No",
           Number.Round(CramersV, 3),
           if CramersV < 0.1 then "Negligible"
           else if CramersV < 0.3 then "Weak"
           else if CramersV < 0.5 then "Moderate"
           else "Strong",
           Number.Round(MinExp, 1), N }})
in
    Result
```

---

## 6. `stg_ztest_purchase`

**Purpose.** Compare the refund rate of passengers who bought **Online** with those who bought at the **Station**, among disrupted journeys.

**Source.** `fact_ticket`, rows with `is_disrupted = 1` (4,172 tickets).

**Method.** Two-proportion z-test with a pooled standard error. The result table also reports the difference in proportions with a 95% confidence interval (unpooled standard error), so the effect size is visible next to the p-value logic. |z| > 1.96 is significant at 5%.

**Result.** Online 28.62% (n = 1,429) vs Station 25.85% (n = 2,743). Difference +2.77 percentage points, 95% CI from -0.09 to +5.63 points, z = 1.92. **Not significant.**

**Reading it.** The result is borderline: the interval crosses zero, so there is no sufficient evidence of a difference. That is different from proving there is none. No customer-service recommendation should rest on this test.

**Why M and not DAX or SQL.** One fixed comparison over all disrupted journeys. M keeps it in the same refresh chain without touching the shared gold schema.

```m
let
    Source = Table.SelectColumns(fact_ticket,
        {"purchase_type", "is_disrupted", "is_refund_requested"}),
    Disrupted = Table.SelectRows(Source, each [is_disrupted] = 1
        and [is_refund_requested] <> null and [purchase_type] <> null),
    G = Table.Group(Disrupted, {"purchase_type"},
        {{"n", each Table.RowCount(_), Int64.Type},
         {"refunds", each List.Sum([is_refund_requested]), Int64.Type}}),

    Online = Table.SelectRows(G, each [purchase_type] = "Online"){0},
    Station = Table.SelectRows(G, each [purchase_type] = "Station"){0},
    n1 = Online[n], x1 = Online[refunds],
    n2 = Station[n], x2 = Station[refunds],
    p1 = x1 / n1,
    p2 = x2 / n2,
    pp = (x1 + x2) / (n1 + n2),
    SE = Number.Sqrt(pp * (1 - pp) * (1 / n1 + 1 / n2)),
    z = (p1 - p2) / SE,
    SEdiff = Number.Sqrt(p1 * (1 - p1) / n1 + p2 * (1 - p2) / n2),
    Diff = p1 - p2,

    Result = #table(
        type table [Test = text, refund_rate_online = number, refund_rate_station = number,
            difference = number, diff_ci_low = number, diff_ci_high = number,
            n_online = Int64.Type, n_station = Int64.Type,
            z_score = number, result = text],
        {{ "Refund rate: Online vs Station (disrupted only)",
           Number.Round(p1, 4), Number.Round(p2, 4),
           Number.Round(Diff, 4),
           Number.Round(Diff - 1.96 * SEdiff, 4),
           Number.Round(Diff + 1.96 * SEdiff, 4),
           n1, n2, Number.Round(z, 3),
           if Number.Abs(z) > 1.96 then "Significant (5%)" else "Not significant" }})
in
    Result
```

---

## 7. `stg_test_summary`

**Purpose.** One tidy table that combines the four test results, so the report page can show a single scorecard (test, statistic, significance, effect size, strength, sample size, and a confidence interval where one exists).

**Source.** Queries 3 to 6. It does not read from Databricks. Each test query returns one row, so `{0}` takes that row.

**Result (4 rows).**

| sort_order | test | statistic | significant | effect size | strength | n |
|---|---|---|---|---|---|---|
| 1 | Kruskal-Wallis | H = 125.63 | Yes | 0.118 (epsilon squared) | Medium | 1,062 |
| 2 | Chi-square (all tickets) | 7,766.09 | Yes | 0.495 (Cramer's V) | Moderate | 31,653 |
| 3 | Chi-square (disrupted only) | 22.96 | Yes | 0.074 (Cramer's V) | Negligible | 4,172 |
| 4 | z-test (Online vs Station) | z = 1.92 | No | 2.77 points | Inconclusive | 4,172 |

The z-test row also carries `ci_low` = -0.09 and `ci_high` = 5.63 (percentage points). The other rows have nulls there.

**Message of the page.** Four tests, four different verdicts: significant does not mean important.

```m
let
    K  = stg_kruskal_delay{0},
    C1 = stg_chisq_refund{0},
    C2 = stg_chisq_refund_disrupted{0},
    Z  = stg_ztest_purchase{0},

    Result = #table(
        type table [
            sort_order = Int64.Type,
            test = text,
            question = text,
            statistic_name = text,
            statistic = number,
            significant = text,
            effect_name = text,
            effect_size = number,
            effect_strength = text,
            n = Int64.Type,
            ci_low = nullable number,
            ci_high = nullable number,
            note = text
        ],
        {
            { 1, "Kruskal-Wallis", "Do delay minutes differ by cause?",
              "H", K[H], K[significant],
              "epsilon squared", K[epsilon_squared], K[strength], K[n_delayed],
              null, null,
              "Weather is most frequent, Signal failure is longest" },

            { 2, "Chi-square (all tickets)", "Is refund linked to journey status?",
              "chi-square", C1[chi_square], C1[significant],
              "Cramer's V", C1[cramers_v], C1[strength], C1[n_tickets],
              null, null,
              "Driven by eligibility rule: on-time journeys have zero refunds" },

            { 3, "Chi-square (disrupted only)", "Do cancellations trigger more refunds than delays?",
              "chi-square", C2[chi_square], C2[significant],
              "Cramer's V", C2[cramers_v], C2[strength], C2[n_tickets],
              null, null,
              "Real but negligible: 30.4% vs 23.8%" },

            { 4, "z-test (Online vs Station)", "Do online buyers request more refunds?",
              "z", Z[z_score], if Z[result] = "Not significant" then "No" else "Yes",
              "difference (points)", Number.Round(Z[difference] * 100, 2),
              if Z[result] = "Not significant" then "Inconclusive" else "Significant",
              Z[n_online] + Z[n_station],
              Number.Round(Z[diff_ci_low] * 100, 2), Number.Round(Z[diff_ci_high] * 100, 2),
              "Confidence interval crosses zero" }
        }
    )
in
    Result
```

---

## Appendix: DAX and Python used on the Statistical Evidence page

These sit on top of the M tables above.

**Outlier counts (respond to slicers, count the fixed flag from M):**

```dax
Outlier Count =
CALCULATE (
    COUNTROWS ( fact_ticket ),
    fact_ticket[Ticket Price_outlier_flag] IN { "High Outlier", "Low Outlier" }
)

Outlier % =
DIVIDE ( [Outlier Count], COUNTROWS ( fact_ticket ) )
```

**Effect-size bar (SVG) for the scorecard.** Set the measure's Data category to Image URL. Rows with a confidence interval (the z-test) draw the interval with a dashed zero line. Other rows draw four strength blocks.

```dax
Effect Visual =
VAR Lvl =
    SWITCH (
        SELECTEDVALUE ( stg_test_summary[effect_strength] ),
        "Negligible", 1,
        "Small", 2, "Weak", 2,
        "Medium", 3, "Moderate", 3,
        "Large", 4, "Strong", 4,
        0
    )
VAR Lo = SELECTEDVALUE ( stg_test_summary[ci_low] )
VAR Hi = SELECTEDVALUE ( stg_test_summary[ci_high] )
VAR Pt = SELECTEDVALUE ( stg_test_summary[effect_size] )
VAR Dark = "%237B2D26"
VAR Light = "%23D9D9D9"
VAR Bars =
    "<rect x='0' y='8' width='46' height='12' fill='" & IF ( Lvl >= 1, Dark, Light ) & "'/>"
        & "<rect x='50' y='8' width='46' height='12' fill='" & IF ( Lvl >= 2, Dark, Light ) & "'/>"
        & "<rect x='100' y='8' width='46' height='12' fill='" & IF ( Lvl >= 3, Dark, Light ) & "'/>"
        & "<rect x='150' y='8' width='46' height='12' fill='" & IF ( Lvl >= 4, Dark, Light ) & "'/>"
VAR CI =
    "<line x1='40' y1='2' x2='40' y2='26' stroke='%238C8C8C' stroke-dasharray='3'/>"
        & "<line x1='" & ROUND ( ( Lo + 2 ) * 20, 1 ) & "' y1='14' x2='" & ROUND ( ( Hi + 2 ) * 20, 1 ) & "' y2='14' stroke='%23222222' stroke-width='3'/>"
        & "<circle cx='" & ROUND ( ( Pt + 2 ) * 20, 1 ) & "' cy='14' r='5' fill='" & Dark & "'/>"
VAR Body = IF ( ISBLANK ( Lo ), Bars, CI )
RETURN
    "data:image/svg+xml;utf8,<svg xmlns='http://www.w3.org/2000/svg' width='200' height='28'>" & Body & "</svg>"
```

**Python visual: refund rate by journey status with 95% Wilson confidence intervals.** Fields: `transaction_id`, `journey_status`, `is_refund_requested` from `fact_ticket` (no summarization). Result: On Time 0.0% (0 of 27,481), Delayed 23.8% (546 of 2,292), Cancelled 30.4% (572 of 1,880).

```python
import numpy as np
import matplotlib.pyplot as plt
from matplotlib.ticker import PercentFormatter

df = dataset
order = ["On Time", "Delayed", "Cancelled"]
g = df.groupby("journey_status")["is_refund_requested"].agg(["sum", "count"]).reindex(order)
k, n = g["sum"].values, g["count"].values
p = k / n

# Wilson 95% confidence interval
z = 1.96
center = (p + z**2 / (2 * n)) / (1 + z**2 / n)
half = z * np.sqrt(p * (1 - p) / n + z**2 / (4 * n**2)) / (1 + z**2 / n)
low = np.clip(center - half, 0, 1)
high = np.clip(center + half, 0, 1)

fig, ax = plt.subplots(figsize=(6, 4))
fig.patch.set_alpha(0)
ax.set_facecolor("none")

colors = ["#A39E99", "#7B2D26", "#7B2D26"]
ax.bar(order, p, color=colors, width=0.55,
       yerr=[p - low, high - p], capsize=6, ecolor="#222222")

for i in range(len(order)):
    ax.text(i, high[i] + 0.012, f"{p[i]:.1%}\n{int(k[i]):,}/{int(n[i]):,}",
            ha="center", va="bottom", fontsize=9, color="#222222")

ax.set_ylim(0, max(high) * 1.3)
ax.yaxis.set_major_formatter(PercentFormatter(1.0))
ax.spines[["top", "right"]].set_visible(False)
ax.tick_params(labelsize=9)
plt.tight_layout()
plt.show()
```

---

## Limitations

- All tests describe **association, not causation**.
- The data covers **four months** (Jan-Apr 2024), so there is no annual seasonality.
- Some trains are marked delayed with 0 delay minutes. They were kept in the Kruskal-Wallis test and should be treated as a data-quality note.
- Critical values are hard-coded 5% chi-square values for up to 8 and 6 degrees of freedom. Extend the lists if the number of categories grows.
