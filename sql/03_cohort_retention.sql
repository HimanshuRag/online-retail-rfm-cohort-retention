-- ============================================================================
-- 03_cohort_retention.sql
-- Monthly acquisition-cohort retention, 2010-01 .. 2011-12 cohorts.
--
-- Base            : sales (deduplicated, completed, attributed product sales)
-- Acquisition     : calendar month of the customer's first qualifying purchase
--                   in the full dataset (Dec 2009 - Dec 2011). Customers first
--                   seen in Dec 2009 are therefore NOT counted as 2010 cohorts.
-- Activity        : customer placed >= 1 qualifying order in a calendar month
-- Month index     : months since acquisition month (Month 0 = acquisition, 100%)
-- Observation end : Dec 2011 is partial (data ends 2011-12-09). Cells whose
--                   activity month is 2011-12 are flagged is_partial_month = 1;
--                   cells after 2011-12 are not yet observable (NULL).
-- ============================================================================

DROP TABLE IF EXISTS cohort_activity;
CREATE TABLE cohort_activity AS
SELECT DISTINCT customer_id, SUBSTR(invoice_date, 1, 7) AS activity_month
FROM sales;

DROP TABLE IF EXISTS cohort_customers;
CREATE TABLE cohort_customers AS
SELECT customer_id, MIN(activity_month) AS cohort_month
FROM cohort_activity
GROUP BY customer_id;

DROP TABLE IF EXISTS cohort_retention_long;
CREATE TABLE cohort_retention_long AS
WITH bounds AS (
    SELECT MAX(SUBSTR(invoice_date, 1, 7)) AS last_month FROM sales
),
sizes AS (
    SELECT cohort_month, COUNT(*) AS cohort_size
    FROM cohort_customers
    WHERE cohort_month BETWEEN '2010-01' AND '2011-12'
    GROUP BY cohort_month
),
grid AS (  -- Month 0..12 for every cohort
    SELECT s.cohort_month, s.cohort_size, m.month_index
    FROM sizes s
    CROSS JOIN (SELECT 0 AS month_index UNION ALL SELECT 1 UNION ALL SELECT 2 UNION ALL SELECT 3
                UNION ALL SELECT 4 UNION ALL SELECT 5 UNION ALL SELECT 6 UNION ALL SELECT 7
                UNION ALL SELECT 8 UNION ALL SELECT 9 UNION ALL SELECT 10 UNION ALL SELECT 11
                UNION ALL SELECT 12) m
),
indexed AS (
    SELECT c.cohort_month,
           (CAST(SUBSTR(a.activity_month, 1, 4) AS INTEGER) - CAST(SUBSTR(c.cohort_month, 1, 4) AS INTEGER)) * 12
         + (CAST(SUBSTR(a.activity_month, 6, 2) AS INTEGER) - CAST(SUBSTR(c.cohort_month, 6, 2) AS INTEGER)) AS month_index,
           a.customer_id
    FROM cohort_activity a
    JOIN cohort_customers c USING (customer_id)
),
active AS (
    SELECT cohort_month, month_index, COUNT(DISTINCT customer_id) AS active_customers
    FROM indexed
    GROUP BY cohort_month, month_index
),
labelled AS (
    SELECT g.cohort_month, g.cohort_size, g.month_index,
           STRFTIME('%Y-%m', DATE(g.cohort_month || '-01', '+' || g.month_index || ' months')) AS activity_month
    FROM grid g
)
SELECT
    l.cohort_month,
    l.cohort_size,
    l.month_index,
    l.activity_month,
    CASE WHEN l.activity_month > (SELECT last_month FROM bounds) THEN NULL
         ELSE CAST(COALESCE(a.active_customers, 0) AS INTEGER) END AS active_customers,
    CASE WHEN l.activity_month > (SELECT last_month FROM bounds) THEN NULL
         ELSE ROUND(100.0 * COALESCE(a.active_customers, 0) / l.cohort_size, 2) END AS retention_pct,
    CASE WHEN l.activity_month = (SELECT last_month FROM bounds) THEN 1 ELSE 0 END AS is_partial_month,
    CASE WHEN l.activity_month > (SELECT last_month FROM bounds) THEN 1 ELSE 0 END AS is_unobserved
FROM labelled l
LEFT JOIN active a
       ON a.cohort_month = l.cohort_month AND a.month_index = l.month_index
ORDER BY l.cohort_month, l.month_index;

-- Wide matrix: active customer counts and retention % side by side.
DROP TABLE IF EXISTS cohort_retention_matrix;
CREATE TABLE cohort_retention_matrix AS
SELECT
    cohort_month,
    cohort_size,
    CAST(MAX(CASE WHEN month_index = 0  THEN active_customers END) AS INTEGER) AS m00_customers,
    CAST(MAX(CASE WHEN month_index = 1  THEN active_customers END) AS INTEGER) AS m01_customers,
    CAST(MAX(CASE WHEN month_index = 2  THEN active_customers END) AS INTEGER) AS m02_customers,
    CAST(MAX(CASE WHEN month_index = 3  THEN active_customers END) AS INTEGER) AS m03_customers,
    CAST(MAX(CASE WHEN month_index = 4  THEN active_customers END) AS INTEGER) AS m04_customers,
    CAST(MAX(CASE WHEN month_index = 5  THEN active_customers END) AS INTEGER) AS m05_customers,
    CAST(MAX(CASE WHEN month_index = 6  THEN active_customers END) AS INTEGER) AS m06_customers,
    CAST(MAX(CASE WHEN month_index = 7  THEN active_customers END) AS INTEGER) AS m07_customers,
    CAST(MAX(CASE WHEN month_index = 8  THEN active_customers END) AS INTEGER) AS m08_customers,
    CAST(MAX(CASE WHEN month_index = 9  THEN active_customers END) AS INTEGER) AS m09_customers,
    CAST(MAX(CASE WHEN month_index = 10 THEN active_customers END) AS INTEGER) AS m10_customers,
    CAST(MAX(CASE WHEN month_index = 11 THEN active_customers END) AS INTEGER) AS m11_customers,
    CAST(MAX(CASE WHEN month_index = 12 THEN active_customers END) AS INTEGER) AS m12_customers,
    MAX(CASE WHEN month_index = 0  THEN retention_pct END) AS m00_retention_pct,
    MAX(CASE WHEN month_index = 1  THEN retention_pct END) AS m01_retention_pct,
    MAX(CASE WHEN month_index = 2  THEN retention_pct END) AS m02_retention_pct,
    MAX(CASE WHEN month_index = 3  THEN retention_pct END) AS m03_retention_pct,
    MAX(CASE WHEN month_index = 4  THEN retention_pct END) AS m04_retention_pct,
    MAX(CASE WHEN month_index = 5  THEN retention_pct END) AS m05_retention_pct,
    MAX(CASE WHEN month_index = 6  THEN retention_pct END) AS m06_retention_pct,
    MAX(CASE WHEN month_index = 7  THEN retention_pct END) AS m07_retention_pct,
    MAX(CASE WHEN month_index = 8  THEN retention_pct END) AS m08_retention_pct,
    MAX(CASE WHEN month_index = 9  THEN retention_pct END) AS m09_retention_pct,
    MAX(CASE WHEN month_index = 10 THEN retention_pct END) AS m10_retention_pct,
    MAX(CASE WHEN month_index = 11 THEN retention_pct END) AS m11_retention_pct,
    MAX(CASE WHEN month_index = 12 THEN retention_pct END) AS m12_retention_pct
FROM cohort_retention_long
GROUP BY cohort_month, cohort_size
ORDER BY cohort_month;

-- Repeat-purchase behaviour by cohort and overall.
-- Repeat customer = 2 or more distinct qualifying invoices over the full history.
DROP TABLE IF EXISTS cohort_repeat_purchase;
CREATE TABLE cohort_repeat_purchase AS
WITH freq AS (
    SELECT customer_id, COUNT(DISTINCT invoice) AS orders FROM sales GROUP BY customer_id
),
later AS (
    SELECT customer_id, COUNT(*) AS active_months FROM cohort_activity GROUP BY customer_id
),
per_cohort AS (
    SELECT c.cohort_month,
           COUNT(*) AS customers,
           SUM(f.orders >= 2) AS repeat_customers,
           SUM(l.active_months >= 2) AS customers_active_in_later_month
    FROM cohort_customers c
    JOIN freq f USING (customer_id)
    JOIN later l USING (customer_id)
    GROUP BY c.cohort_month
)
SELECT cohort_month, customers, repeat_customers,
       ROUND(100.0 * repeat_customers / customers, 2) AS repeat_purchase_rate_pct,
       customers_active_in_later_month,
       ROUND(100.0 * customers_active_in_later_month / customers, 2) AS later_month_return_rate_pct
FROM per_cohort
UNION ALL
SELECT 'ALL COHORTS (2009-12 to 2011-12)', COUNT(*), SUM(f.orders >= 2),
       ROUND(100.0 * SUM(f.orders >= 2) / COUNT(*), 2),
       SUM(l.active_months >= 2),
       ROUND(100.0 * SUM(l.active_months >= 2) / COUNT(*), 2)
FROM cohort_customers c JOIN freq f USING (customer_id) JOIN later l USING (customer_id)
ORDER BY cohort_month;

-- Headline retention summary: pooled Month-1 retention for cohorts whose
-- Month 1 is fully observed (activity month before the partial final month).
DROP TABLE IF EXISTS cohort_retention_summary;
CREATE TABLE cohort_retention_summary AS
WITH bounds AS (SELECT MAX(SUBSTR(invoice_date, 1, 7)) AS last_month FROM sales),
m1 AS (
    SELECT * FROM cohort_retention_long
    WHERE month_index = 1 AND is_unobserved = 0 AND is_partial_month = 0
)
SELECT 'Month-1 retention, 2010-01 to 2011-10 cohorts (pooled)' AS metric,
       SUM(cohort_size) AS cohort_customers,
       SUM(active_customers) AS active_customers,
       ROUND(100.0 * SUM(active_customers) / SUM(cohort_size), 2) AS retention_pct
FROM m1 WHERE cohort_month >= '2010-01'
UNION ALL
SELECT 'Month-3 retention, 2010-01 to 2011-08 cohorts (pooled)',
       SUM(cohort_size), SUM(active_customers),
       ROUND(100.0 * SUM(active_customers) / SUM(cohort_size), 2)
FROM cohort_retention_long
WHERE month_index = 3 AND is_unobserved = 0 AND is_partial_month = 0 AND cohort_month >= '2010-01'
UNION ALL
SELECT 'Month-6 retention, 2010-01 to 2011-05 cohorts (pooled)',
       SUM(cohort_size), SUM(active_customers),
       ROUND(100.0 * SUM(active_customers) / SUM(cohort_size), 2)
FROM cohort_retention_long
WHERE month_index = 6 AND is_unobserved = 0 AND is_partial_month = 0 AND cohort_month >= '2010-01'
UNION ALL
SELECT 'Month-12 retention, 2010-01 to 2010-11 cohorts (pooled)',
       SUM(cohort_size), SUM(active_customers),
       ROUND(100.0 * SUM(active_customers) / SUM(cohort_size), 2)
FROM cohort_retention_long
WHERE month_index = 12 AND is_unobserved = 0 AND is_partial_month = 0 AND cohort_month >= '2010-01';
