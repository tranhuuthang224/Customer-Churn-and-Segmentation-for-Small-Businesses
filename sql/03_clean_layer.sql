-- ============================================================================
-- 03_clean_layer.sql
-- Purpose : Build the cleaned analytics layer (dimensions & fact tables) in
--           DuckDB based on verified findings from 02_data_audit.sql.
--
-- Verified Cleaning Rules:
--   1. Floating-point dust: Clamp positive discount noise (e.g. 5.55e-17) to 0.
--   2. Pure zero voids: Exclude 9,470 rows where QUANTITY=0, SALES_VALUE=0,
--      and all rounded discounts=0 (0.36% of rows, $0 sales, $0 coupons).
--   3. Preserve basket-level coupon adjustments (4,955 rows carrying $10,328.53
--      in manufacturer coupons) & free promo items (4,451 rows) via line_type.
--   4. Fuel flagging: Flag GASOLINE / KIOSK-GAS / FUEL SKUs (24,962 rows,
--      quantity recorded in milli-gallons, e.g., 8007 = 8.007 gal) so unit-based
--      grocery metrics are not distorted while preserving $633,957.26 fuel sales.
--   5. Demographics: ALWAYS LEFT JOIN (only 32.04% of households have survey
--      demographics, and they spend ~2.7x more -> INNER JOIN causes severe
--      selection bias). Impute missing fields as 'Unknown' + has_demographic.
--   6. Panel ramp-up flag: Weeks 1-16 are panel onboarding (88 -> 1,309 HH),
--      and Week 102 only has 6 days. Stable full-panel window = Weeks 17-101.
--
-- Verified Financial Formulas (checked to $0.01 against shelf prices):
--   - retailer_discount   = ABS(clean_retail_disc) + ABS(clean_coupon_match_disc)
--   - mfg_coupon_discount = ABS(clean_coupon_disc)
--   - shelf_value         = SALES_VALUE + retailer_discount
--   - customer_paid       = GREATEST(SALES_VALUE + clean_coupon_disc, 0.0)
-- ============================================================================

-- 1. Product Dimension
CREATE OR REPLACE TABLE dim_products AS
SELECT
    PRODUCT_ID,
    MANUFACTURER,
    COALESCE(NULLIF(TRIM(DEPARTMENT), ''), 'UNKNOWN')         AS department,
    COALESCE(NULLIF(TRIM(BRAND), ''), 'UNKNOWN')              AS brand,
    COALESCE(NULLIF(TRIM(COMMODITY_DESC), ''), 'UNKNOWN')     AS commodity_desc,
    COALESCE(NULLIF(TRIM(SUB_COMMODITY_DESC), ''), 'UNKNOWN') AS sub_commodity_desc,
    COALESCE(NULLIF(TRIM(CURR_SIZE_OF_PRODUCT), ''), 'UNKNOWN') AS product_size,
    CASE
        WHEN UPPER(TRIM(COALESCE(DEPARTMENT, ''))) = 'KIOSK-GAS'
          OR UPPER(TRIM(COALESCE(SUB_COMMODITY_DESC, ''))) LIKE '%GASOLINE%'
          OR UPPER(TRIM(COALESCE(COMMODITY_DESC, ''))) = 'FUEL'
        THEN TRUE
        ELSE FALSE
    END AS is_fuel_product
FROM raw_products;

-- 2. Cleaned Transaction Lines
CREATE OR REPLACE TABLE clean_transactions AS
WITH base AS (
    SELECT
        t.household_key,
        t.BASKET_ID,
        t.DAY,
        t.WEEK_NO,
        t.STORE_ID,
        t.TRANS_TIME,
        t.PRODUCT_ID,
        t.QUANTITY,
        ROUND(CAST(t.SALES_VALUE AS DOUBLE), 2) AS sales_value,
        CASE WHEN t.RETAIL_DISC > 0 THEN 0.0 ELSE ROUND(CAST(t.RETAIL_DISC AS DOUBLE), 2) END AS retail_disc,
        CASE WHEN t.COUPON_DISC > 0 THEN 0.0 ELSE ROUND(CAST(t.COUPON_DISC AS DOUBLE), 2) END AS coupon_disc,
        CASE WHEN t.COUPON_MATCH_DISC > 0 THEN 0.0 ELSE ROUND(CAST(t.COUPON_MATCH_DISC AS DOUBLE), 2) END AS coupon_match_disc,
        p.is_fuel_product
    FROM raw_transactions t
    LEFT JOIN dim_products p ON t.PRODUCT_ID = p.PRODUCT_ID
)
SELECT
    household_key,
    BASKET_ID,
    DAY,
    WEEK_NO,
    CAST(FLOOR((WEEK_NO - 1) / 4.0) AS INTEGER) + 1 AS period_4wk,
    (WEEK_NO BETWEEN 17 AND 101)             AS is_stable_period,
    STORE_ID,
    TRANS_TIME,
    PRODUCT_ID,
    QUANTITY,
    CASE
        WHEN is_fuel_product THEN ROUND(QUANTITY / 1000.0, 3)
        ELSE CAST(QUANTITY AS DOUBLE)
    END AS adjusted_quantity,
    is_fuel_product,
    CASE
        WHEN is_fuel_product AND QUANTITY > 0 THEN 'fuel_purchase'
        WHEN QUANTITY > 0 AND sales_value > 0 THEN 'regular_purchase'
        WHEN QUANTITY > 0 AND sales_value = 0 THEN 'free_promo_item'
        WHEN QUANTITY = 0 AND (coupon_disc < 0 OR coupon_match_disc < 0) THEN 'coupon_adjustment'
        WHEN QUANTITY = 0 AND retail_disc < 0 THEN 'retail_disc_adjustment'
        ELSE 'pos_adjustment'
    END AS line_type,
    sales_value,
    ABS(retail_disc) + ABS(coupon_match_disc)                 AS retailer_discount,
    ABS(coupon_disc)                                          AS mfg_coupon_discount,
    ABS(retail_disc) + ABS(coupon_match_disc) + ABS(coupon_disc) AS total_discount,
    ROUND(sales_value + ABS(retail_disc) + ABS(coupon_match_disc), 2) AS shelf_value,
    ROUND(GREATEST(sales_value + coupon_disc, 0.0), 2)        AS customer_paid
FROM base
WHERE NOT (
    QUANTITY = 0
    AND sales_value = 0
    AND retail_disc = 0
    AND coupon_disc = 0
    AND coupon_match_disc = 0
);

-- 3. Basket-Level Fact Table (fast grain for RFM, Cohort, Churn & Power BI)
CREATE OR REPLACE TABLE fact_baskets AS
SELECT
    BASKET_ID,
    household_key,
    MIN(DAY)                                                  AS day,
    MIN(WEEK_NO)                                              AS week_no,
    MIN(period_4wk)                                           AS period_4wk,
    BOOL_AND(is_stable_period)                                AS is_stable_period,
    MIN(STORE_ID)                                             AS store_id,
    MIN(TRANS_TIME)                                           AS trans_time,
    COUNT(*)                                                  AS total_lines,
    COUNT(DISTINCT CASE WHEN QUANTITY > 0 THEN PRODUCT_ID END) AS distinct_products,
    SUM(CASE WHEN NOT is_fuel_product AND QUANTITY > 0 THEN QUANTITY ELSE 0 END) AS grocery_units,
    BOOL_OR(is_fuel_product)                                  AS has_fuel,
    BOOL_OR(mfg_coupon_discount > 0)                          AS used_mfg_coupon,
    BOOL_OR(retailer_discount > 0)                            AS used_retail_promo,
    ROUND(SUM(sales_value), 2)                                AS basket_sales,
    ROUND(SUM(CASE WHEN NOT is_fuel_product THEN sales_value ELSE 0 END), 2) AS grocery_sales,
    ROUND(SUM(CASE WHEN is_fuel_product THEN sales_value ELSE 0 END), 2)     AS fuel_sales,
    ROUND(SUM(retailer_discount), 2)                          AS basket_retailer_disc,
    ROUND(SUM(mfg_coupon_discount), 2)                        AS basket_mfg_coupon,
    ROUND(SUM(shelf_value), 2)                                AS basket_shelf_value,
    ROUND(SUM(customer_paid), 2)                              AS basket_customer_paid
FROM clean_transactions
GROUP BY BASKET_ID, household_key
HAVING SUM(sales_value) > 0 OR SUM(QUANTITY) > 0 OR SUM(mfg_coupon_discount) > 0;

-- 4. Customer Dimension (all 2,500 households preserved via LEFT JOIN)
CREATE OR REPLACE TABLE dim_customers AS
WITH hh_stats AS (
    SELECT
        household_key,
        MIN(day)                          AS first_day,
        MAX(day)                          AS last_day,
        MIN(week_no)                      AS first_week,
        MAX(week_no)                      AS last_week,
        COUNT(DISTINCT BASKET_ID)         AS total_baskets,
        ROUND(SUM(basket_sales), 2)       AS total_sales,
        ROUND(SUM(basket_retailer_disc), 2) AS total_retailer_disc,
        ROUND(SUM(basket_mfg_coupon), 2)  AS total_mfg_coupon
    FROM fact_baskets
    GROUP BY household_key
),
camp_target AS (
    SELECT
        household_key,
        COUNT(DISTINCT CAMPAIGN) AS campaigns_targeted
    FROM raw_campaign_table
    GROUP BY household_key
),
camp_redeem AS (
    SELECT
        household_key,
        COUNT(*) AS total_coupons_redeemed,
        COUNT(DISTINCT CAMPAIGN) AS campaigns_redeemed
    FROM raw_coupon_redempt
    GROUP BY household_key
)
SELECT
    s.household_key,
    (d.household_key IS NOT NULL)                             AS has_demographic,
    COALESCE(TRIM(d.AGE_DESC), 'Unknown')                     AS age_group,
    COALESCE(TRIM(d.MARITAL_STATUS_CODE), 'Unknown')          AS marital_status,
    COALESCE(TRIM(d.INCOME_DESC), 'Unknown')                  AS income_group,
    COALESCE(TRIM(d.HOMEOWNER_DESC), 'Unknown')               AS homeowner_status,
    COALESCE(TRIM(d.HH_COMP_DESC), 'Unknown')                 AS hh_composition,
    COALESCE(TRIM(d.HOUSEHOLD_SIZE_DESC), 'Unknown')          AS hh_size,
    COALESCE(TRIM(d.KID_CATEGORY_DESC), 'Unknown')            AS kid_category,
    s.first_day,
    s.last_day,
    s.first_week,
    s.last_week,
    s.total_baskets,
    s.total_sales,
    s.total_retailer_disc,
    s.total_mfg_coupon,
    COALESCE(ct.campaigns_targeted, 0)                        AS campaigns_targeted,
    COALESCE(cr.campaigns_redeemed, 0)                        AS campaigns_redeemed,
    COALESCE(cr.total_coupons_redeemed, 0)                    AS total_coupons_redeemed
FROM hh_stats s
LEFT JOIN raw_demographics d ON s.household_key = d.household_key
LEFT JOIN camp_target ct     ON s.household_key = ct.household_key
LEFT JOIN camp_redeem cr     ON s.household_key = cr.household_key;

-- 5. Campaign Dimension
CREATE OR REPLACE TABLE dim_campaigns AS
SELECT
    d.CAMPAIGN                                                AS campaign_id,
    TRIM(d.DESCRIPTION)                                       AS campaign_type,
    d.START_DAY                                               AS start_day,
    d.END_DAY                                                 AS end_day,
    (d.END_DAY - d.START_DAY + 1)                             AS duration_days,
    COUNT(DISTINCT ct.household_key)                          AS targeted_hh,
    COUNT(DISTINCT cr.household_key)                          AS redeeming_hh,
    COUNT(cr.COUPON_UPC)                                      AS total_redemptions,
    ROUND(
        100.0 * COUNT(DISTINCT cr.household_key) / NULLIF(COUNT(DISTINCT ct.household_key), 0),
        2
    )                                                         AS hh_redemption_rate_pct
FROM raw_campaign_desc d
LEFT JOIN raw_campaign_table ct ON d.CAMPAIGN = ct.CAMPAIGN
LEFT JOIN raw_coupon_redempt cr ON d.CAMPAIGN = cr.CAMPAIGN
GROUP BY 1, 2, 3, 4, 5;
