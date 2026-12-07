-- ============================================================================
-- 02_data_audit.sql
-- Purpose : Comprehensive Data Quality Audit across all Dunnhumby tables
--           (row counts, time span, missing/anomalous values, key integrity,
--           discount conventions, demographic & campaign coverage).
-- ============================================================================

-- 1. Table Row Counts Overview
SELECT 'raw_transactions'   AS table_name, COUNT(*) AS row_count FROM raw_transactions
UNION ALL
SELECT 'raw_products',       COUNT(*) FROM raw_products
UNION ALL
SELECT 'raw_demographics',   COUNT(*) FROM raw_demographics
UNION ALL
SELECT 'raw_campaign_desc',  COUNT(*) FROM raw_campaign_desc
UNION ALL
SELECT 'raw_campaign_table', COUNT(*) FROM raw_campaign_table
UNION ALL
SELECT 'raw_coupon',         COUNT(*) FROM raw_coupon
UNION ALL
SELECT 'raw_coupon_redempt', COUNT(*) FROM raw_coupon_redempt;

-- 2. Transaction Coverage & Time Span
SELECT
    COUNT(*)                        AS total_rows,
    COUNT(DISTINCT household_key)   AS unique_households,
    COUNT(DISTINCT BASKET_ID)       AS unique_baskets,
    COUNT(DISTINCT PRODUCT_ID)      AS unique_products,
    COUNT(DISTINCT STORE_ID)        AS unique_stores,
    MIN(DAY)                        AS min_day,
    MAX(DAY)                        AS max_day,
    MIN(WEEK_NO)                    AS min_week,
    MAX(WEEK_NO)                    AS max_week,
    ROUND(SUM(SALES_VALUE), 2)      AS total_sales_value
FROM raw_transactions;

-- 3. Anomaly & Sign-Convention Checks on Transactions
SELECT
    SUM(CASE WHEN household_key IS NULL THEN 1 ELSE 0 END) AS null_household,
    SUM(CASE WHEN BASKET_ID IS NULL THEN 1 ELSE 0 END)     AS null_basket,
    SUM(CASE WHEN PRODUCT_ID IS NULL THEN 1 ELSE 0 END)    AS null_product,
    SUM(CASE WHEN QUANTITY <= 0 THEN 1 ELSE 0 END)         AS qty_le_zero,
    SUM(CASE WHEN SALES_VALUE < 0 THEN 1 ELSE 0 END)       AS sales_lt_zero,
    SUM(CASE WHEN SALES_VALUE = 0 THEN 1 ELSE 0 END)       AS sales_eq_zero,
    SUM(CASE WHEN QUANTITY > 0 AND SALES_VALUE = 0 THEN 1 ELSE 0 END) AS free_items_qty_gt0_sales0,
    SUM(CASE WHEN RETAIL_DISC > 0 THEN 1 ELSE 0 END)       AS retail_disc_positive,
    SUM(CASE WHEN RETAIL_DISC < 0 THEN 1 ELSE 0 END)       AS retail_disc_negative,
    SUM(CASE WHEN COUPON_DISC < 0 THEN 1 ELSE 0 END)       AS coupon_disc_negative,
    SUM(CASE WHEN COUPON_MATCH_DISC < 0 THEN 1 ELSE 0 END) AS coupon_match_negative,
    MAX(QUANTITY)                                          AS max_quantity,
    MAX(SALES_VALUE)                                       AS max_sales_value
FROM raw_transactions;

-- 4. Duplicate Check at Grain (BASKET_ID, PRODUCT_ID)
SELECT
    COUNT(*) AS total_rows,
    COUNT(DISTINCT (BASKET_ID, PRODUCT_ID)) AS distinct_basket_product,
    COUNT(*) - COUNT(DISTINCT (BASKET_ID, PRODUCT_ID)) AS duplicate_basket_product_rows
FROM raw_transactions;

-- 5. Referential Integrity & Coverage Across Dimensions
WITH tx_hh AS (SELECT DISTINCT household_key FROM raw_transactions),
     tx_prod AS (SELECT DISTINCT PRODUCT_ID FROM raw_transactions)
SELECT
    (SELECT COUNT(*) FROM tx_hh) AS tx_households,
    (SELECT COUNT(*) FROM tx_hh t JOIN raw_demographics d ON t.household_key = d.household_key) AS hh_with_demographics,
    ROUND(
        100.0 * (SELECT COUNT(*) FROM tx_hh t JOIN raw_demographics d ON t.household_key = d.household_key)
        / (SELECT COUNT(*) FROM tx_hh), 2
    ) AS demo_coverage_pct,
    (SELECT COUNT(DISTINCT household_key) FROM raw_campaign_table) AS hh_targeted_by_campaign,
    (SELECT COUNT(DISTINCT household_key) FROM raw_coupon_redempt) AS hh_redeemed_coupon,
    (SELECT COUNT(*) FROM tx_prod) AS tx_products,
    (SELECT COUNT(*) FROM tx_prod tp LEFT JOIN raw_products p ON tp.PRODUCT_ID = p.PRODUCT_ID WHERE p.PRODUCT_ID IS NULL) AS orphan_products;

-- 6. Inspect Zero-Quantity / Zero-Sales / Gasoline Outliers
SELECT
    p.DEPARTMENT,
    p.COMMODITY_DESC,
    COUNT(*) AS row_count,
    ROUND(SUM(t.SALES_VALUE), 2) AS total_sales,
    SUM(t.QUANTITY) AS total_qty,
    MAX(t.QUANTITY) AS max_qty
FROM raw_transactions t
LEFT JOIN raw_products p ON t.PRODUCT_ID = p.PRODUCT_ID
WHERE t.QUANTITY = 0 OR t.SALES_VALUE <= 0 OR t.QUANTITY > 100
GROUP BY 1, 2
ORDER BY row_count DESC
LIMIT 15;

-- 7. Campaign Types Summary
SELECT
    d.DESCRIPTION AS campaign_type,
    COUNT(DISTINCT d.CAMPAIGN) AS num_campaigns,
    MIN(d.START_DAY) AS earliest_start_day,
    MAX(d.END_DAY) AS latest_end_day,
    ROUND(AVG(d.END_DAY - d.START_DAY + 1), 1) AS avg_duration_days,
    COUNT(DISTINCT ct.household_key) AS unique_targeted_hh,
    COUNT(DISTINCT cr.household_key) AS unique_redeeming_hh
FROM raw_campaign_desc d
LEFT JOIN raw_campaign_table ct ON d.CAMPAIGN = ct.CAMPAIGN
LEFT JOIN raw_coupon_redempt cr ON d.CAMPAIGN = cr.CAMPAIGN
GROUP BY 1
ORDER BY 1;
