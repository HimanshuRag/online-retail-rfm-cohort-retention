-- ============================================================================
-- 04_pareto_and_geo_kpis.sql
-- Revenue concentration (Pareto) and geographic market KPIs.
--
-- Pareto : customers ranked by Monetary (attributed product sales) descending;
--          NTILE(100) splits customers into 100 equal-sized groups, so
--          "Top 5%" = percentile groups 1..5. Ties broken by customer_id.
-- Geo    : product lines only (non-product codes excluded), deduplicated.
--          Revenue = completed product sales incl. guest checkouts.
--          AOV = revenue / distinct sales invoices.
--          Cancellation rate (invoices) = cancellation invoices
--                                        / (sales invoices + cancellation invoices)
--          Cancellation rate (value)    = cancelled product value / product sales revenue
-- ============================================================================

DROP TABLE IF EXISTS pareto_customer_curve;
CREATE TABLE pareto_customer_curve AS
WITH ranked AS (
    SELECT customer_id, monetary,
           ROW_NUMBER() OVER (ORDER BY monetary DESC, customer_id ASC) AS revenue_rank,
           COUNT(*)     OVER ()                                        AS total_customers,
           SUM(monetary) OVER ()                                       AS total_revenue
    FROM rfm_customers
)
SELECT revenue_rank,
       customer_id,
       monetary AS revenue_gbp,
       ROUND(100.0 * revenue_rank / total_customers, 4) AS cumulative_customer_pct,
       ROUND(100.0 * SUM(monetary) OVER (ORDER BY revenue_rank ROWS UNBOUNDED PRECEDING) / total_revenue, 4) AS cumulative_revenue_pct
FROM ranked
ORDER BY revenue_rank;

DROP TABLE IF EXISTS pareto_revenue_concentration;
CREATE TABLE pareto_revenue_concentration AS
WITH p AS (
    SELECT customer_id, monetary,
           NTILE(100) OVER (ORDER BY monetary DESC, customer_id ASC) AS pct_group
    FROM rfm_customers
),
tot AS (SELECT COUNT(*) AS customers, SUM(monetary) AS revenue FROM rfm_customers),
tiers AS (
    SELECT 1 AS n, 'Top 1%'  AS customer_tier, 1  AS max_group UNION ALL
    SELECT 2, 'Top 5%',  5  UNION ALL
    SELECT 3, 'Top 10%', 10 UNION ALL
    SELECT 4, 'Top 20%', 20 UNION ALL
    SELECT 5, 'Top 50%', 50 UNION ALL
    SELECT 6, 'All customers', 100
)
SELECT t.customer_tier,
       COUNT(p.customer_id)                                                AS customers,
       ROUND(100.0 * COUNT(p.customer_id) / (SELECT customers FROM tot), 2) AS pct_of_customers,
       ROUND(SUM(p.monetary), 2)                                           AS revenue_gbp,
       ROUND(100.0 * SUM(p.monetary) / (SELECT revenue FROM tot), 2)       AS revenue_share_pct,
       ROUND(SUM(p.monetary) / COUNT(p.customer_id), 2)                    AS avg_revenue_per_customer_gbp
FROM tiers t
JOIN p ON p.pct_group <= t.max_group
GROUP BY t.n, t.customer_tier
ORDER BY t.n;

-- Lorenz / Pareto deciles: revenue share of each customer decile (1 = highest spend).
DROP TABLE IF EXISTS pareto_deciles;
CREATE TABLE pareto_deciles AS
WITH d AS (
    SELECT monetary, NTILE(10) OVER (ORDER BY monetary DESC, customer_id ASC) AS customer_decile
    FROM rfm_customers
)
SELECT customer_decile,
       COUNT(*) AS customers,
       ROUND(SUM(monetary), 2) AS revenue_gbp,
       ROUND(100.0 * SUM(monetary) / (SELECT SUM(monetary) FROM rfm_customers), 2) AS revenue_share_pct,
       ROUND(SUM(100.0 * SUM(monetary) / (SELECT SUM(monetary) FROM rfm_customers))
             OVER (ORDER BY customer_decile), 2) AS cumulative_revenue_share_pct
FROM d
GROUP BY customer_decile
ORDER BY customer_decile;

DROP TABLE IF EXISTS geo_market_kpis;
CREATE TABLE geo_market_kpis AS
WITH base AS (
    SELECT * FROM tx WHERE is_duplicate = 0 AND is_non_product = 0
),
s AS (
    SELECT country,
           SUM(line_revenue) AS revenue,
           COUNT(DISTINCT invoice) AS sales_invoices,
           COUNT(DISTINCT customer_id) AS identified_customers,
           SUM(CASE WHEN customer_id IS NULL THEN line_revenue ELSE 0 END) AS guest_revenue
    FROM base
    WHERE is_cancellation = 0 AND quantity > 0 AND price > 0
    GROUP BY country
),
c AS (
    SELECT country,
           COUNT(DISTINCT invoice) AS cancellation_invoices,
           -SUM(line_revenue) AS cancelled_value
    FROM base
    WHERE is_cancellation = 1
    GROUP BY country
),
m AS (
    SELECT s.country, s.revenue, s.sales_invoices, s.identified_customers, s.guest_revenue,
           COALESCE(c.cancellation_invoices, 0) AS cancellation_invoices,
           COALESCE(c.cancelled_value, 0) AS cancelled_value
    FROM s LEFT JOIN c USING (country)
),
ranked AS (
    SELECT *, ROW_NUMBER() OVER (ORDER BY revenue DESC, country) AS market_rank FROM m
),
grouped AS (
    SELECT CASE
             WHEN country = 'United Kingdom' THEN 'United Kingdom'
             WHEN market_rank <= 6 THEN country
             ELSE 'Other international'
           END AS market,
           MIN(CASE WHEN country = 'United Kingdom' THEN 0
                    WHEN market_rank <= 6 THEN market_rank
                    ELSE 99 END) AS sort_order,
           COUNT(*) AS countries_in_group,
           SUM(revenue) AS revenue,
           SUM(sales_invoices) AS sales_invoices,
           SUM(identified_customers) AS identified_customers,
           SUM(guest_revenue) AS guest_revenue,
           SUM(cancellation_invoices) AS cancellation_invoices,
           SUM(cancelled_value) AS cancelled_value
    FROM ranked
    GROUP BY 1
)
SELECT market,
       countries_in_group,
       identified_customers,
       sales_invoices,
       ROUND(revenue, 2) AS product_revenue_gbp,
       ROUND(100.0 * revenue / (SELECT SUM(revenue) FROM m), 2) AS revenue_share_pct,
       ROUND(revenue / sales_invoices, 2) AS avg_order_value_gbp,
       cancellation_invoices,
       ROUND(100.0 * cancellation_invoices / (sales_invoices + cancellation_invoices), 2) AS cancellation_rate_invoices_pct,
       ROUND(cancelled_value, 2) AS cancelled_value_gbp,
       ROUND(100.0 * cancelled_value / revenue, 2) AS cancellation_rate_value_pct,
       ROUND(guest_revenue, 2) AS guest_revenue_gbp,
       ROUND(100.0 * guest_revenue / revenue, 2) AS guest_revenue_share_pct,
       sort_order
FROM grouped
UNION ALL
SELECT 'ALL MARKETS', COUNT(*), SUM(identified_customers), SUM(sales_invoices),
       ROUND(SUM(revenue), 2), 100.0,
       ROUND(SUM(revenue) / SUM(sales_invoices), 2),
       SUM(cancellation_invoices),
       ROUND(100.0 * SUM(cancellation_invoices) / (SUM(sales_invoices) + SUM(cancellation_invoices)), 2),
       ROUND(SUM(cancelled_value), 2),
       ROUND(100.0 * SUM(cancelled_value) / SUM(revenue), 2),
       ROUND(SUM(guest_revenue), 2),
       ROUND(100.0 * SUM(guest_revenue) / SUM(revenue), 2),
       100
FROM m
ORDER BY 14, 5 DESC;

-- Country-level detail (all countries) for drill-down.
DROP TABLE IF EXISTS geo_country_detail;
CREATE TABLE geo_country_detail AS
WITH base AS (
    SELECT * FROM tx WHERE is_duplicate = 0 AND is_non_product = 0
),
s AS (
    SELECT country, SUM(line_revenue) AS revenue, COUNT(DISTINCT invoice) AS sales_invoices,
           COUNT(DISTINCT customer_id) AS identified_customers,
           SUM(CASE WHEN customer_id IS NULL THEN line_revenue ELSE 0 END) AS guest_revenue
    FROM base WHERE is_cancellation = 0 AND quantity > 0 AND price > 0
    GROUP BY country
),
c AS (
    SELECT country, COUNT(DISTINCT invoice) AS cancellation_invoices, -SUM(line_revenue) AS cancelled_value
    FROM base WHERE is_cancellation = 1 GROUP BY country
)
SELECT s.country,
       s.identified_customers,
       s.sales_invoices,
       ROUND(s.revenue, 2) AS product_revenue_gbp,
       ROUND(100.0 * s.revenue / (SELECT SUM(revenue) FROM s), 2) AS revenue_share_pct,
       ROUND(s.revenue / s.sales_invoices, 2) AS avg_order_value_gbp,
       COALESCE(c.cancellation_invoices, 0) AS cancellation_invoices,
       ROUND(100.0 * COALESCE(c.cancellation_invoices, 0) / (s.sales_invoices + COALESCE(c.cancellation_invoices, 0)), 2) AS cancellation_rate_invoices_pct,
       ROUND(COALESCE(c.cancelled_value, 0), 2) AS cancelled_value_gbp,
       ROUND(100.0 * COALESCE(c.cancelled_value, 0) / s.revenue, 2) AS cancellation_rate_value_pct,
       ROUND(s.guest_revenue, 2) AS guest_revenue_gbp
FROM s LEFT JOIN c USING (country)
ORDER BY s.revenue DESC, s.country;
