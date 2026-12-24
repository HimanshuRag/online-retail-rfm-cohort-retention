# Online Retail II — Data Quality, RFM Segmentation & Cohort Retention

**Business Analyst portfolio project by Himanshu Raghav** · [GitHub: HimanshuRag](https://github.com/HimanshuRag)

An end-to-end retail analytics case study on the public **UCI Online Retail II** dataset (1,067,371 invoice lines from a UK online gift retailer, 1 Dec 2009 – 9 Dec 2011). The project builds a reproducible **Python → SQLite → SQL** pipeline that reconciles gross-to-net revenue, segments customers with **RFM**, measures **monthly cohort retention**, quantifies **Pareto revenue concentration** and compares **UK vs international markets**, and turns the results into costed executive recommendations.

**Skills demonstrated:** SQL (CTEs, window functions NTILE, ROW_NUMBER, conditional aggregation) · Python/Pandas · Data quality & ETL · KPI design · RFM segmentation · Cohort retention analysis · Executive storytelling

---

## Executive summary — key findings

| # | Finding | Evidence |
|---|---|---|
| 1 | **£17,068,582.74 net attributed product revenue** from identified customers, 88.50% of the £19,287,250.57 loaded line value. | dq_revenue_bridge.csv |
| 2 | **£2,575,278.90 of valid product sales (2,922 invoices) has no Customer ID** — 13.11% of all valid product sales — and is invisible to CRM. | dq_revenue_bridge.csv, geo_market_kpis.csv |
| 3 | **Champions are 25.00% of customers (1,463) but generate 68.92% of attributed revenue** (£11,763,307.46). | rfm_segment_summary.csv |
| 4 | **829 lapsed high-value customers (At Risk + Cannot Lose Them)** hold £1,595,242.09 of historical revenue (9.35%) and are the win-back priority. | rfm_segment_summary.csv |
| 5 | **Only about 1 in 5 new customers is active the month after acquisition**: pooled Month-1 retention is 20.97% (982 of 4,682) for 2010-01 to 2011-10 cohorts; Month-12 retention is 18.43%. | cohort_retention_summary.csv |
| 6 | **72.35% of identified customers placed 2+ orders** (4,234 of 5,852). | cohort_repeat_purchase.csv |
| 7 | **Revenue is highly concentrated: the top 20% of customers generate 77.32%**, and the top 1% generate 32.09%. | pareto_revenue_concentration.csv |
| 8 | **The UK is 85.53% of product revenue**; EIRE (3 identified customers) and the Netherlands (AOV £2,545.25, 5.48× UK) behave like wholesale accounts. | geo_market_kpis.csv |

---

## 1. Data quality — gross-to-net revenue bridge

The two workbook sheets overlap on 1–9 Dec 2010, so exact duplicates are removed first. Each remaining line is then assigned to exactly one bucket in priority order.

| Step | Line rows | % of loaded rows | Invoices | Revenue (£) | % of loaded revenue |
|---|---:|---:|---:|---:|---:|
| Loaded rows (both sheets combined) | 1,067,371 | 100.00% | 53,628 | 19,287,250.57 | 100.00% |
| Less: exact duplicate rows | 34,335 | 3.22% | 5,391 | 431,716.87 | 2.24% |
| Less: cancellations / returns (Invoice C%) | 19,104 | 1.79% | 8,292 | -1,462,050.61 | -7.58% |
| Less: non-product stock codes (postage, fees, manual, adjustments, tests) | 4,612 | 0.43% | 4,443 | 673,722.67 | 3.49% |
| Less: non-positive quantity or price (stock adjustments, zero-price) | 5,963 | 0.56% | 5,330 | 0.00 | 0.00% |
| Less: missing Customer ID (unattributed guest product sales) | 226,761 | 21.24% | 2,922 | 2,575,278.90 | 13.35% |
| **Net attributed product revenue** | **776,596** | **72.76%** | **36,594** | **17,068,582.74** | **88.50%** |

Source: outputs/tables/dq_revenue_bridge.csv. Reference points (dq_reference_totals.csv): deduplicated recorded line value £18,855,533.70 (1,033,036 rows); valid product sales including guest checkouts £19,643,861.64.

![Revenue reconciliation bridge](outputs/charts/01_revenue_reconciliation_bridge.svg)

---

## 2. RFM customer segmentation

Recency, Frequency and Monetary are calculated per identified customer as of **10 Dec 2011** (day after the last invoice), scored into quintiles with NTILE(5), and mapped to 11 business segments using an R × F rule grid (see docs/kpi_dictionary.md).

| Segment | Customers | % of customers | Revenue (£) | Revenue share | Avg order value (£) | Avg recency (days) | Avg frequency |
|---|---:|---:|---:|---:|---:|---:|---:|
| Champions | 1,463 | 25.00% | 11,763,307.46 | 68.92% | 515.28 | 20.5 | 15.60 |
| Loyal Customers | 518 | 8.85% | 1,676,927.51 | 9.82% | 383.21 | 104.9 | 8.45 |
| At Risk | 757 | 12.94% | 1,091,836.95 | 6.40% | 369.61 | 372.2 | 3.90 |
| Cannot Lose Them | 72 | 1.23% | 503,405.14 | 2.95% | 427.34 | 327.8 | 16.36 |
| Potential Loyalists | 431 | 7.37% | 456,381.40 | 2.67% | 339.06 | 25.2 | 3.12 |
| Lost | 894 | 15.28% | 361,436.26 | 2.12% | 336.53 | 555.0 | 1.20 |
| Need Attention | 269 | 4.60% | 338,507.90 | 1.98% | 400.60 | 113.0 | 3.14 |
| Hibernating | 617 | 10.54% | 259,117.34 | 1.52% | 318.33 | 314.9 | 1.32 |
| New Customers | 164 | 2.80% | 258,215.12 | 1.51% | 1,016.59 | 11.3 | 1.55 |
| About to Sleep | 383 | 6.54% | 205,450.00 | 1.20% | 395.10 | 105.9 | 1.36 |
| Promising | 284 | 4.85% | 153,997.65 | 0.90% | 381.18 | 38.2 | 1.42 |

Source: outputs/tables/rfm_segment_summary.csv (5,852 customers). Champions + Loyal Customers = 1,981 customers and 78.74% of revenue.

![RFM segment overview](outputs/charts/02_rfm_segment_overview.svg)

---

## 3. Monthly cohort retention

A customer's cohort is the month of their first qualifying purchase across the full history. Retention at Month *k* is the share of the cohort with at least one order *k* calendar months later. December 2011 is partial (data ends 9 Dec 2011).

| Pooled metric | Cohort customers | Active customers | Retention |
|---|---:|---:|---:|
| Month-1 retention, 2010-01 to 2011-10 cohorts | 4,682 | 982 | 20.97% |
| Month-3 retention, 2010-01 to 2011-08 cohorts | 4,273 | 901 | 21.09% |
| Month-6 retention, 2010-01 to 2011-05 cohorts | 3,957 | 730 | 18.45% |
| Month-12 retention, 2010-01 to 2010-11 cohorts | 3,288 | 606 | 18.43% |

Source: outputs/tables/cohort_retention_summary.csv. Retention stabilises around 18–21% after the first month, which points to a loyal repeat core rather than steady decay. Full matrix: outputs/tables/cohort_retention_matrix.csv.

**Repeat purchase rate (all cohorts, 2009-12 to 2011-12):** 4,234 of 5,852 customers (72.35%) placed two or more orders; 4,094 (69.96%) were active in two or more distinct months (cohort_repeat_purchase.csv).

![Cohort retention heatmap](outputs/charts/03_cohort_retention_heatmap.svg)

---

## 4. Pareto concentration & geographic KPIs

| Customer tier | Customers | % of customers | Revenue (£) | Revenue share | Avg revenue / customer (£) |
|---|---:|---:|---:|---:|---:|
| Top 1% | 59 | 1.01% | 5,476,742.84 | 32.09% | 92,826.15 |
| Top 5% | 295 | 5.04% | 8,890,785.31 | 52.09% | 30,138.26 |
| Top 10% | 590 | 10.08% | 10,926,852.65 | 64.02% | 18,520.09 |
| Top 20% | 1,180 | 20.16% | 13,197,314.85 | 77.32% | 11,184.17 |
| Top 50% | 2,950 | 50.41% | 15,984,668.81 | 93.65% | 5,418.53 |
| All customers | 5,852 | 100.00% | 17,068,582.74 | 100.00% | 2,916.71 |

Source: outputs/tables/pareto_revenue_concentration.csv (tiers from NTILE(100)).

![Pareto revenue concentration](outputs/charts/04_pareto_revenue_concentration.svg)

| Market | Identified customers | Sales invoices | Product revenue (£) | Revenue share | AOV (£) | Cancellation rate (invoices) | Cancelled value % |
|---|---:|---:|---:|---:|---:|---:|---:|
| United Kingdom | 5,334 | 36,184 | 16,801,019.39 | 85.53% | 464.32 | 15.42% | 3.76% |
| EIRE | 3 | 581 | 623,414.16 | 3.17% | 1,073.00 | 20.08% | 3.26% |
| Netherlands | 22 | 216 | 549,773.41 | 2.80% | 2,545.25 | 4.85% | 0.67% |
| Germany | 107 | 753 | 383,289.00 | 1.95% | 509.02 | 27.25% | 2.27% |
| France | 93 | 598 | 311,090.29 | 1.58% | 520.22 | 15.66% | 5.68% |
| Australia | 15 | 89 | 167,800.01 | 0.85% | 1,885.39 | 17.59% | 0.90% |
| Other international | 290 | 1,095 | 807,475.38 | 4.11% | 737.42 | 18.10% | 4.02% |
| ALL MARKETS | 5,864 | 39,516 | 19,643,861.64 | 100.00% | 497.11 | 15.78% | 3.65% |

Source: outputs/tables/geo_market_kpis.csv. Market revenue includes guest checkouts (country is always recorded). The ALL MARKETS customer count exceeds 5,852 because 12 customers bought from more than one country.

---

## Recommendations (summary)

Full quantified recommendations with transparent assumptions: [docs/executive_recommendations.md](docs/executive_recommendations.md)

1. **Win back 829 lapsed high-value customers** (At Risk + Cannot Lose Them; £1,595,242.09 historical revenue).
2. **Capture Customer ID at guest checkout** to unlock £2,575,278.90 of unattributed revenue for CRM.
3. **Cancellation root-cause analysis and controls** — £716,462.57 of cancelled product value; two outlier credit notes are 34.29% of it.
4. **Key-account management for high-AOV international wholesale markets** (EIRE, Netherlands, Australia: £1,340,987.58).

---

## Methodology

1. **Extract:** scripts/download_data.py downloads and unzips the UCI archive; src/build_portfolio.py reads both sheets with pandas/openpyxl and loads them into SQLite table raw_transactions.
2. **Stage:** a typed table tx trims and upper-cases codes, computes line revenue = Quantity × Price, and flags exact duplicates, cancellations and non-product stock codes.
3. **Audit:** sql/01_data_quality_audit.sql builds the mutually exclusive gross-to-net bridge and the analysis base sales (deduplicated, completed, product, identified-customer lines).
4. **Analyse:** sql/02 RFM, sql/03 cohorts, sql/04 Pareto and geography — all in SQL.
5. **Publish:** summary tables exported to outputs/tables/, four charts rendered with matplotlib to outputs/charts/.

**Key assumptions & caveats**
- Exact duplicate = identical values in all eight business columns; the first occurrence is kept.
- Non-product codes: POST, DOT, M, BANK CHARGES, AMAZONFEE, CRUK, S, D, ADJUST, ADJUST2, C2, C3, B, TEST001, TEST002, GIFT and gift_0001_* vouchers. DCGS*, PADS and SP1002 have product descriptions and are treated as products.
- RFM Monetary is gross of customer returns.
- Cohort activity is measured in calendar months; Dec 2011 is partial.
- The Dec 2009 cohort is left-censored and is excluded from the 2010–2011 matrix, but customers acquired then are correctly excluded from later cohorts.

---

## Repository map

```
online-retail-rfm-cohort-retention/
├── README.md
├── LICENSE                          MIT, 2026 Himanshu Raghav
├── requirements.txt
├── .gitignore                       excludes raw data, databases, spreadsheets, archives
├── scripts/
│   └── download_data.py             download & unzip UCI Online Retail II
├── src/
│   └── build_portfolio.py           load → SQLite → run SQL → export tables → charts
├── sql/
│   ├── 01_data_quality_audit.sql    gross-to-net revenue bridge, issue profile
│   ├── 02_rfm_segmentation.sql      RFM scores and 11 segments
│   ├── 03_cohort_retention.sql      monthly cohort retention, repeat purchase rate
│   └── 04_pareto_and_geo_kpis.sql   Pareto concentration, UK vs international KPIs
├── docs/
│   ├── kpi_dictionary.md            KPI definitions, SQL logic, grain, caveats
│   └── executive_recommendations.md quantified recommendations
└── outputs/
    ├── tables/                      summary CSVs
    └── charts/                      four executive PNG charts
```

## How to reproduce

```bash
# from the repository root
python -m venv .venv && source .venv/bin/activate
pip install -r requirements.txt

python scripts/download_data.py          # saves to ../_raw/online-retail-ii/
python src/build_portfolio.py            # builds DB, runs SQL, exports tables and charts
```

Optional arguments: --dest DIR for the download script; --raw-dir DIR and --db PATH for the build script.

To inspect the SQL directly (SQLite 3.25+ for window functions):

```bash
sqlite3 ../_raw/online-retail-ii/online_retail.db < sql/02_rfm_segmentation.sql
```

## Data source

Chen, D. (2012). *Online Retail II* [Dataset]. UCI Machine Learning Repository. https://doi.org/10.24432/C5CG6D — raw files are not redistributed in this repository.

## License

MIT © 2026 Himanshu Raghav — see [LICENSE](LICENSE).
