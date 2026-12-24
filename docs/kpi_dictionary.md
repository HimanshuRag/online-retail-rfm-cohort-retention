# KPI Dictionary — Online Retail II Customer & Revenue Analytics

**Owner:** Himanshu Raghav · **Grain of source data:** one invoice line (product on an invoice)
**Source:** UCI Machine Learning Repository, *Online Retail II* (dataset 502), 1 Dec 2009 – 9 Dec 2011, GBP.
**Currency:** all money values are GBP (£), computed as `Quantity × Price` per line.

## Common definitions used across KPIs

| Term | Definition |
|---|---|
| Loaded rows | All rows from both workbook sheets, stacked: `Year 2009-2010` (525,461) + `Year 2010-2011` (541,910) = 1,067,371. |
| Exact duplicate | A row identical to an earlier row on all eight business columns (Invoice, StockCode, Description, Quantity, InvoiceDate, Price, Customer ID, Country). The first copy is kept. Includes the 1–9 Dec 2010 overlap, where every row in the first sheet also appears in the second. |
| Cancellation | `Invoice LIKE 'C%'`. |
| Non-product stock code | `POST, DOT, M, BANK CHARGES, AMAZONFEE, CRUK, S, D, ADJUST, ADJUST2, C2, C3, B, TEST001, TEST002, GIFT` and gift-voucher codes `gift_0001_*` (upper-cased in staging). `DCGS*`, `PADS` and `SP1002` carry real product descriptions and are kept as products. |
| Valid product sale | Not a duplicate, not a cancellation, product stock code, `Quantity > 0`, `Price > 0`. |
| Net attributed product revenue | Valid product sales with a non-null Customer ID (staging table `sales`). This is the base for RFM, cohorts and Pareto. |
| Snapshot date | `DATE(MAX(invoice_date)) + 1 day` = 2011-12-10. |

Bridge buckets are **mutually exclusive** and applied in priority order: duplicate → cancellation → non-product → non-positive quantity/price → missing Customer ID → net attributed product sale.

---

## 1. Data quality & revenue reconciliation (`sql/01_data_quality_audit.sql` → `dq_revenue_bridge.csv`, `dq_reference_totals.csv`, `dq_issue_profile.csv`)

| Metric | Business definition | SQL logic | Grain | Caveat / data-quality note |
|---|---|---|---|---|
| Loaded line value | Total recorded `Quantity × Price` across both sheets before any cleaning. | `SUM(line_revenue)` over `tx` | Dataset | Includes duplicated overlap rows and negative cancellation lines, so it is a *recorded* value, not sales. |
| Duplicate rows / value | Extra copies of identical lines. | `ROW_NUMBER() OVER (PARTITION BY <8 columns> ORDER BY row_id) > 1` | Line | 22,523 rows of the overlap period appear in both sheets; the rest are repeats within a sheet. Could in rare cases be genuine identical re-scans, but exact timestamp matches make duplication far more likely. |
| Cancellation value | Value reversed by credit notes. | `invoice LIKE 'C%'` after duplicate removal | Line | Negative. One cancellation line has positive quantity (C496350, code M). |
| Non-product value | Postage, carriage, fees, manual entries, discounts, samples, adjustments, bad debt, gift vouchers, tests. | `is_non_product = 1`, not duplicate, not cancellation | Line | Mixed signs; net positive. Excluded so revenue reflects merchandise. |
| Non-positive quantity/price rows | Stock adjustments, damages, zero-price giveaways not already excluded. | `quantity <= 0 OR price <= 0` after prior exclusions | Line | Net value £0.00 because remaining rows are zero-priced. |
| Unattributed guest revenue | Valid product sales with no Customer ID. | `customer_id IS NULL` after prior exclusions | Line | Cannot be linked to a customer, so excluded from RFM/cohorts; still real revenue. |
| Net attributed product revenue | Valid product sales linked to a Customer ID. | `bucket_order = 6` | Line | Before deducting customer returns (see reference totals for attributed product cancellations). |
| Issue profile counts | Independent counts of each issue on the deduplicated data. | Separate `SUM(CASE ...)` per check | Line | Issues overlap (e.g. a cancellation usually has Quantity ≤ 0); do **not** add these rows together. |

## 2. RFM segmentation (`sql/02_rfm_segmentation.sql` → `rfm_segment_summary.csv`, `rfm_segment_rules.csv`)

| Metric | Business definition | SQL logic | Grain | Caveat / data-quality note |
|---|---|---|---|---|
| Recency (days) | Days since the customer's last qualifying purchase. | `JULIANDAY(snapshot_date) − JULIANDAY(DATE(MAX(invoice_date)))` | Customer | Snapshot = 2011-12-10. |
| Frequency (orders) | Number of distinct qualifying invoices. | `COUNT(DISTINCT invoice)` | Customer | Invoices, not lines. |
| Monetary (£) | Total attributed product revenue. | `SUM(line_revenue)` | Customer | Gross of returns; customer cancellations are not deducted. |
| R / F / M score | Quintile score 1–5. | `6 − NTILE(5) OVER (ORDER BY recency_days, customer_id)`; `NTILE(5) OVER (ORDER BY frequency, customer_id)`; `NTILE(5) OVER (ORDER BY monetary, customer_id)` | Customer | `customer_id` tie-breaker makes quintiles deterministic. Quintiles are relative, not absolute thresholds. |
| Segment | Business-friendly label from R and F scores. | See rule grid below | Customer | M is reported (avg_m_score) but not used in the label, following the common R×F grid. |
| % of customers | Segment customers / all scored customers. | `COUNT(*) / total` | Segment | 5,852 scored customers. |
| Revenue share % | Segment monetary / total monetary. | `SUM(monetary) / total` | Segment | Sum of rounded segment revenues can differ from the total by £0.01. |
| Avg order value | Segment revenue / segment orders. | `SUM(monetary) / SUM(frequency)` | Segment | Weighted, not average of customer AOVs. |
| Avg recency days | Mean recency in the segment. | `AVG(recency_days)` | Segment | |

**Segment rule grid (R rows × F columns):**

| R \ F | 1 | 2 | 3 | 4 | 5 |
|---|---|---|---|---|---|
| 5 | New Customers | New Customers | Potential Loyalists | Champions | Champions |
| 4 | Promising | Promising | Potential Loyalists | Champions | Champions |
| 3 | About to Sleep | About to Sleep | Need Attention | Loyal Customers | Loyal Customers |
| 2 | Hibernating | Hibernating | At Risk | At Risk | Cannot Lose Them |
| 1 | Lost | Lost | At Risk | At Risk | Cannot Lose Them |

## 3. Cohort retention (`sql/03_cohort_retention.sql` → `cohort_retention_matrix.csv`, `cohort_retention_long.csv`, `cohort_retention_summary.csv`, `cohort_repeat_purchase.csv`)

| Metric | Business definition | SQL logic | Grain | Caveat / data-quality note |
|---|---|---|---|---|
| Acquisition cohort | Month of a customer's first qualifying purchase in the full history. | `MIN(SUBSTR(invoice_date,1,7))` | Customer | Customers first seen in Dec 2009 are not counted as 2010 cohorts. Dec 2009 itself is left-censored. |
| Cohort size | Customers acquired in the cohort month. | `COUNT(*)` | Cohort | |
| Active customers (Month k) | Cohort customers with ≥ 1 qualifying order in the calendar month k months after acquisition. | month difference = `(Y2−Y1)*12 + (M2−M1)` | Cohort × month index | Calendar-month activity, not 30-day windows. |
| Retention % (Month k) | Active customers ÷ cohort size. | `100.0 * active / cohort_size` | Cohort × month index | Month 0 = 100% by definition. NULL = not yet observable. |
| Partial month flag | Activity month is Dec 2011 (data ends 9 Dec 2011). | `is_partial_month` | Cell | Starred cells understate retention. |
| Pooled Month-N retention | Sum of active customers ÷ sum of cohort sizes over cohorts whose Month N is fully observed. | `cohort_retention_summary` | KPI | Pooled, so larger cohorts weigh more. |
| Repeat purchase rate | Customers with ≥ 2 distinct qualifying invoices ÷ customers. | `SUM(orders >= 2) / COUNT(*)` | Cohort / all | Later cohorts have had less time to repeat, so their rates are lower by construction. |
| Later-month return rate | Customers active in ≥ 2 distinct months ÷ customers. | `customers_active_in_later_month` | Cohort / all | |

## 4. Pareto & geography (`sql/04_pareto_and_geo_kpis.sql` → `pareto_revenue_concentration.csv`, `pareto_deciles.csv`, `geo_market_kpis.csv`, `geo_country_detail.csv`)

| Metric | Business definition | SQL logic | Grain | Caveat / data-quality note |
|---|---|---|---|---|
| Top N% revenue share | Share of attributed product revenue from the highest-spending N% of customers. | `NTILE(100) OVER (ORDER BY monetary DESC, customer_id)`, keep groups ≤ N | Tier | NTILE groups are as equal as possible; e.g. "Top 20%" contains 1,180 of 5,852 customers (20.16%). |
| Customer decile share | Revenue share of each tenth of customers ranked by spend. | `NTILE(10)` | Decile | |
| Market product revenue | Completed product sales including guest checkouts, product codes only, deduplicated. | `is_cancellation = 0 AND quantity > 0 AND price > 0` | Market | Includes guest revenue because country is always known. |
| Market AOV | Product revenue ÷ distinct sales invoices. | `revenue / sales_invoices` | Market | |
| Cancellation rate (invoices) | Cancellation invoices ÷ (sales invoices + cancellation invoices). | distinct `invoice` counts | Market | Invoice-count based. |
| Cancellation rate (value) | Cancelled product value ÷ product revenue. | `−SUM(cancelled line_revenue) / revenue` | Market | |
| Guest revenue share | Guest product revenue ÷ market product revenue. | `customer_id IS NULL` | Market | |
| Identified customers | Distinct Customer IDs with product sales in the market. | `COUNT(DISTINCT customer_id)` | Market | 12 customers bought in more than one country, so the ALL MARKETS total (5,864) exceeds distinct customers (5,852). "Other international" sums country counts. |
