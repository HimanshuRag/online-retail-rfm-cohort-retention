-- ============================================================================
-- 02_rfm_segmentation.sql
-- Customer-level RFM scoring and business-friendly segmentation.
--
-- Base        : sales (net attributed product sales from 01)
-- Snapshot    : DATE(MAX(invoice_date)) + 1 day  -> 2011-12-10
-- Recency     : snapshot date - date of customer's last invoice (days)
-- Frequency   : COUNT(DISTINCT invoice)
-- Monetary    : SUM(Quantity * Price)
-- Scores      : NTILE(5); R reversed so 5 = most recent. customer_id is the
--               tie-breaker so quintiles are deterministic.
-- Segments    : assigned from the R and F scores (rule grid below); M is
--               reported for value context.
-- ============================================================================

DROP TABLE IF EXISTS rfm_customers;
CREATE TABLE rfm_customers AS
WITH snap AS (
    SELECT DATE(MAX(invoice_date), '+1 day') AS snapshot_date FROM tx
),
agg AS (
    SELECT customer_id,
           MAX(invoice_date)          AS last_invoice_ts,
           MIN(invoice_date)          AS first_invoice_ts,
           COUNT(DISTINCT invoice)    AS frequency,
           SUM(line_revenue)          AS monetary
    FROM sales
    GROUP BY customer_id
),
base AS (
    SELECT a.customer_id,
           (SELECT snapshot_date FROM snap) AS snapshot_date,
           CAST(JULIANDAY((SELECT snapshot_date FROM snap)) - JULIANDAY(DATE(a.last_invoice_ts)) AS INTEGER) AS recency_days,
           a.frequency,
           a.monetary AS monetary,
           DATE(a.first_invoice_ts) AS first_purchase_date,
           DATE(a.last_invoice_ts)  AS last_purchase_date
    FROM agg a
),
scored AS (
    SELECT *,
           6 - NTILE(5) OVER (ORDER BY recency_days ASC, customer_id ASC) AS r_score,
           NTILE(5)     OVER (ORDER BY frequency    ASC, customer_id ASC) AS f_score,
           NTILE(5)     OVER (ORDER BY monetary     ASC, customer_id ASC) AS m_score
    FROM base
)
SELECT
    customer_id, snapshot_date, recency_days, frequency, monetary,
    first_purchase_date, last_purchase_date,
    r_score, f_score, m_score,
    r_score || f_score || m_score AS rfm_cell,
    CASE
        WHEN r_score >= 4 AND f_score >= 4 THEN 'Champions'
        WHEN r_score = 3  AND f_score >= 4 THEN 'Loyal Customers'
        WHEN r_score >= 4 AND f_score = 3  THEN 'Potential Loyalists'
        WHEN r_score = 5  AND f_score <= 2 THEN 'New Customers'
        WHEN r_score = 4  AND f_score <= 2 THEN 'Promising'
        WHEN r_score = 3  AND f_score = 3  THEN 'Need Attention'
        WHEN r_score = 3  AND f_score <= 2 THEN 'About to Sleep'
        WHEN r_score <= 2 AND f_score = 5  THEN 'Cannot Lose Them'
        WHEN r_score <= 2 AND f_score >= 3 THEN 'At Risk'
        WHEN r_score = 2  AND f_score <= 2 THEN 'Hibernating'
        ELSE 'Lost'
    END AS segment
FROM scored;

DROP TABLE IF EXISTS rfm_segment_summary;
CREATE TABLE rfm_segment_summary AS
WITH tot AS (
    SELECT COUNT(*) AS customers, SUM(monetary) AS revenue FROM rfm_customers
)
SELECT
    segment,
    COUNT(*)                                                   AS customers,
    ROUND(100.0 * COUNT(*) / (SELECT customers FROM tot), 2)   AS pct_of_customers,
    ROUND(SUM(monetary), 2)                                    AS revenue_gbp,
    ROUND(100.0 * SUM(monetary) / (SELECT revenue FROM tot), 2) AS revenue_share_pct,
    SUM(frequency)                                             AS orders,
    ROUND(SUM(monetary) / SUM(frequency), 2)                   AS avg_order_value_gbp,
    ROUND(AVG(monetary), 2)                                    AS avg_revenue_per_customer_gbp,
    ROUND(AVG(recency_days), 1)                                AS avg_recency_days,
    ROUND(AVG(frequency), 2)                                   AS avg_frequency_orders,
    ROUND(AVG(r_score), 2)                                     AS avg_r_score,
    ROUND(AVG(f_score), 2)                                     AS avg_f_score,
    ROUND(AVG(m_score), 2)                                     AS avg_m_score
FROM rfm_customers
GROUP BY segment
ORDER BY revenue_gbp DESC;

-- Documented rule grid (R score x F score -> segment) for auditability.
DROP TABLE IF EXISTS rfm_segment_rules;
CREATE TABLE rfm_segment_rules AS
SELECT r_score, f_score,
       CASE
        WHEN r_score >= 4 AND f_score >= 4 THEN 'Champions'
        WHEN r_score = 3  AND f_score >= 4 THEN 'Loyal Customers'
        WHEN r_score >= 4 AND f_score = 3  THEN 'Potential Loyalists'
        WHEN r_score = 5  AND f_score <= 2 THEN 'New Customers'
        WHEN r_score = 4  AND f_score <= 2 THEN 'Promising'
        WHEN r_score = 3  AND f_score = 3  THEN 'Need Attention'
        WHEN r_score = 3  AND f_score <= 2 THEN 'About to Sleep'
        WHEN r_score <= 2 AND f_score = 5  THEN 'Cannot Lose Them'
        WHEN r_score <= 2 AND f_score >= 3 THEN 'At Risk'
        WHEN r_score = 2  AND f_score <= 2 THEN 'Hibernating'
        ELSE 'Lost'
       END AS segment,
       COUNT(*) AS customers
FROM rfm_customers
GROUP BY r_score, f_score
ORDER BY r_score DESC, f_score DESC;
