-- ============================================================================
-- 01_data_quality_audit.sql
-- Gross-to-net revenue reconciliation and data-quality audit.
--
-- Input : tx  (built by src/build_portfolio.py from both Excel sheets)
--         one row per source line, with flags:
--           is_duplicate     exact duplicate of an earlier row on all 8 business
--                            columns (the two sheets overlap on 1-9 Dec 2010,
--                            and each sheet also contains internal duplicates)
--           is_cancellation  Invoice LIKE 'C%'
--           is_non_product   service / fee / adjustment / test stock codes
-- Output: dq_classified        every line tagged with exactly one bridge bucket
--         dq_revenue_bridge    gross-to-net waterfall (rows, invoices, revenue)
--         dq_issue_profile     overlapping issue counts (issues are NOT exclusive)
--         dq_non_product_codes breakdown of non-product stock codes
--
-- Bucket priority (mutually exclusive, applied top-down):
--   1 duplicate -> 2 cancellation -> 3 non-product -> 4 non-positive qty/price
--   -> 5 missing Customer ID -> 6 net attributed product sale
-- Revenue = Quantity * Price (GBP).
-- ============================================================================

DROP TABLE IF EXISTS dq_classified;
CREATE TABLE dq_classified AS
SELECT
    t.*,
    CASE
        WHEN is_duplicate = 1                                   THEN 1
        WHEN is_cancellation = 1                                THEN 2
        WHEN is_non_product = 1                                 THEN 3
        WHEN quantity <= 0 OR price <= 0                        THEN 4
        WHEN customer_id IS NULL                                THEN 5
        ELSE 6
    END AS bucket_order
FROM tx t;

DROP TABLE IF EXISTS dq_revenue_bridge;
CREATE TABLE dq_revenue_bridge AS
WITH totals AS (
    SELECT COUNT(*) AS total_rows, SUM(line_revenue) AS total_revenue FROM tx
),
b AS (
    SELECT bucket_order, COUNT(*) AS line_rows, COUNT(DISTINCT invoice) AS invoices,
           SUM(line_revenue) AS revenue
    FROM dq_classified GROUP BY bucket_order
),
steps AS (
    SELECT 0 AS step_order, 'Loaded rows (both sheets combined)' AS step,
           'start' AS step_type, total_rows AS line_rows,
           (SELECT COUNT(DISTINCT invoice) FROM tx) AS invoices,
           total_revenue AS revenue
    FROM totals
    UNION ALL
    SELECT b.bucket_order,
           CASE b.bucket_order
               WHEN 1 THEN 'Less: exact duplicate rows'
               WHEN 2 THEN 'Less: cancellations / returns (Invoice C%)'
               WHEN 3 THEN 'Less: non-product stock codes (postage, fees, manual, adjustments, tests)'
               WHEN 4 THEN 'Less: non-positive quantity or price (stock adjustments, zero-price)'
               WHEN 5 THEN 'Less: missing Customer ID (unattributed guest product sales)'
               ELSE 'Net attributed product revenue'
           END,
           CASE WHEN b.bucket_order = 6 THEN 'result' ELSE 'exclusion' END,
           b.line_rows, b.invoices, b.revenue
    FROM b
)
SELECT
    step_order,
    step,
    step_type,
    line_rows,
    invoices,
    ROUND(revenue, 2) AS revenue_gbp,
    ROUND(100.0 * line_rows / (SELECT total_rows FROM totals), 2) AS pct_of_loaded_rows,
    ROUND(100.0 * revenue / (SELECT total_revenue FROM totals), 2) AS pct_of_loaded_revenue
FROM steps
ORDER BY step_order;

-- Reconciliation check rows: deduplicated recorded value and valid product sales
-- (attributed + guest), useful reference points for the bridge narrative.
DROP TABLE IF EXISTS dq_reference_totals;
CREATE TABLE dq_reference_totals AS
SELECT 'Loaded line value (both sheets)' AS measure,
       COUNT(*) AS line_rows, ROUND(SUM(line_revenue), 2) AS revenue_gbp
FROM tx
UNION ALL
SELECT 'Deduplicated recorded line value', COUNT(*), ROUND(SUM(line_revenue), 2)
FROM tx WHERE is_duplicate = 0
UNION ALL
SELECT 'Valid product sales (incl. guest checkouts, before returns)', COUNT(*), ROUND(SUM(line_revenue), 2)
FROM dq_classified WHERE bucket_order IN (5, 6)
UNION ALL
SELECT 'Net attributed product revenue (identified customers)', COUNT(*), ROUND(SUM(line_revenue), 2)
FROM dq_classified WHERE bucket_order = 6
UNION ALL
SELECT 'Product cancellations linked to a Customer ID', COUNT(*), ROUND(SUM(line_revenue), 2)
FROM tx WHERE is_duplicate = 0 AND is_cancellation = 1 AND is_non_product = 0 AND customer_id IS NOT NULL;

-- Overlapping issue profile: each check counted independently on the raw load,
-- so rows can appear in more than one line. Use the bridge for additive totals.
DROP TABLE IF EXISTS dq_issue_profile;
CREATE TABLE dq_issue_profile AS
WITH checks AS (
    SELECT 1 AS n, 'Rows loaded from sheet "Year 2009-2010"' AS data_quality_check,
           SUM(source_sheet = 'Year 2009-2010') AS line_rows,
           SUM(CASE WHEN source_sheet = 'Year 2009-2010' THEN line_revenue ELSE 0 END) AS revenue
    FROM tx
    UNION ALL
    SELECT 2, 'Rows loaded from sheet "Year 2010-2011"',
           SUM(source_sheet = 'Year 2010-2011'),
           SUM(CASE WHEN source_sheet = 'Year 2010-2011' THEN line_revenue ELSE 0 END)
    FROM tx
    UNION ALL
    SELECT 3, 'Exact duplicate rows (extra copies removed)',
           SUM(is_duplicate), SUM(CASE WHEN is_duplicate = 1 THEN line_revenue ELSE 0 END)
    FROM tx
    UNION ALL
    SELECT 4, 'Cancellation rows (Invoice LIKE ''C%''), deduplicated',
           SUM(is_duplicate = 0 AND is_cancellation = 1),
           SUM(CASE WHEN is_duplicate = 0 AND is_cancellation = 1 THEN line_revenue ELSE 0 END)
    FROM tx
    UNION ALL
    SELECT 5, 'Rows with missing Customer ID, deduplicated',
           SUM(is_duplicate = 0 AND customer_id IS NULL),
           SUM(CASE WHEN is_duplicate = 0 AND customer_id IS NULL THEN line_revenue ELSE 0 END)
    FROM tx
    UNION ALL
    SELECT 6, 'Rows with Quantity <= 0, deduplicated',
           SUM(is_duplicate = 0 AND quantity <= 0),
           SUM(CASE WHEN is_duplicate = 0 AND quantity <= 0 THEN line_revenue ELSE 0 END)
    FROM tx
    UNION ALL
    SELECT 7, 'Rows with Price <= 0, deduplicated',
           SUM(is_duplicate = 0 AND price <= 0),
           SUM(CASE WHEN is_duplicate = 0 AND price <= 0 THEN line_revenue ELSE 0 END)
    FROM tx
    UNION ALL
    SELECT 8, 'Rows with non-product stock code, deduplicated',
           SUM(is_duplicate = 0 AND is_non_product = 1),
           SUM(CASE WHEN is_duplicate = 0 AND is_non_product = 1 THEN line_revenue ELSE 0 END)
    FROM tx
    UNION ALL
    SELECT 9, 'Rows with missing Description, deduplicated',
           SUM(is_duplicate = 0 AND description IS NULL),
           SUM(CASE WHEN is_duplicate = 0 AND description IS NULL THEN line_revenue ELSE 0 END)
    FROM tx
)
SELECT n AS check_order, data_quality_check, line_rows, ROUND(revenue, 2) AS revenue_gbp
FROM checks ORDER BY n;

DROP TABLE IF EXISTS dq_non_product_codes;
CREATE TABLE dq_non_product_codes AS
SELECT stock_code,
       COALESCE(MAX(description), '(no description)') AS example_description,
       COUNT(*) AS line_rows,
       COUNT(DISTINCT invoice) AS invoices,
       ROUND(SUM(line_revenue), 2) AS revenue_gbp
FROM tx
WHERE is_duplicate = 0 AND is_non_product = 1
GROUP BY stock_code
ORDER BY line_rows DESC, stock_code;

-- Analysis base used by 02, 03 and 04: deduplicated, completed product sales
-- lines with an identified customer.
DROP TABLE IF EXISTS sales;
CREATE TABLE sales AS
SELECT row_id, invoice, stock_code, description, quantity, invoice_date, price,
       customer_id, country, line_revenue
FROM dq_classified
WHERE bucket_order = 6;

CREATE INDEX IF NOT EXISTS idx_sales_customer ON sales (customer_id);
