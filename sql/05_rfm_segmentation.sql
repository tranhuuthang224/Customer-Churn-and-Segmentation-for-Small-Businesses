-- ============================================================================
-- 05_rfm_segmentation.sql
-- Purpose : Build 52-week rolling RFM+ customer features & transparent
--           business-rule segments at snapshot DAY 705 (end of complete
--           Week 101; Weeks 50-101 = exact 52 full weeks / 364 days,
--           eliminating both ramp-up and seasonality distortion).
--
-- Outputs : mart_rfm_features (2,500 households, 100% preserved)
--           Note: Notebook 03 enriches this into mart_customer_segments by
--           attaching K-Means behavioral clusters & PCA coordinates.
-- ============================================================================

CREATE OR REPLACE TABLE mart_rfm_features AS
WITH w52 AS (
    SELECT
        household_key,
        COUNT(DISTINCT BASKET_ID)                                  AS freq_52w,
        COUNT(DISTINCT week_no)                                    AS active_weeks_52w,
        ROUND(SUM(basket_sales), 2)                                AS mon_52w,
        ROUND(AVG(basket_sales), 2)                                AS aov_52w,
        ROUND(AVG(grocery_units), 2)                               AS avg_grocery_units_52w,
        ROUND(SUM(basket_retailer_disc), 2)                        AS retailer_disc_52w,
        ROUND(SUM(basket_mfg_coupon), 2)                           AS mfg_coupon_52w,
        ROUND(
            SUM(basket_retailer_disc) / NULLIF(SUM(basket_shelf_value), 0),
            4
        )                                                          AS promo_disc_rate_52w,
        ROUND(AVG(CAST(used_mfg_coupon AS DOUBLE)), 4)             AS coupon_basket_rate_52w,
        ROUND(AVG(CAST(has_fuel AS DOUBLE)), 4)                    AS fuel_basket_rate_52w
    FROM fact_baskets
    WHERE week_no BETWEEN 50 AND 101
    GROUP BY household_key
),
dept_div AS (
    SELECT
        t.household_key,
        COUNT(DISTINCT p.department)                               AS distinct_depts_52w
    FROM clean_transactions t
    JOIN dim_products p ON t.PRODUCT_ID = p.PRODUCT_ID
    WHERE t.WEEK_NO BETWEEN 50 AND 101
      AND t.QUANTITY > 0
    GROUP BY t.household_key
),
base AS (
    SELECT
        c.household_key,
        c.has_demographic,
        c.age_group,
        c.income_group,
        c.hh_composition,
        c.campaigns_targeted,
        c.campaigns_redeemed,
        c.total_coupons_redeemed,
        m.recency_days,
        m.median_ipt_days,
        m.recency_status,
        m.churn_state_2d,
        m.y1_6m_sales,
        m.y2_6m_sales,
        m.yoy_6m_sales_delta,
        m.yoy_6m_sales_pct_change,
        COALESCE(w.freq_52w, 0)                                    AS freq_52w,
        COALESCE(w.active_weeks_52w, 0)                            AS active_weeks_52w,
        COALESCE(w.mon_52w, 0.0)                                   AS mon_52w,
        COALESCE(w.aov_52w, 0.0)                                   AS aov_52w,
        COALESCE(w.avg_grocery_units_52w, 0.0)                     AS avg_grocery_units_52w,
        COALESCE(w.retailer_disc_52w, 0.0)                         AS retailer_disc_52w,
        COALESCE(w.mfg_coupon_52w, 0.0)                            AS mfg_coupon_52w,
        COALESCE(w.promo_disc_rate_52w, 0.0)                       AS promo_disc_rate_52w,
        COALESCE(w.coupon_basket_rate_52w, 0.0)                    AS coupon_basket_rate_52w,
        COALESCE(w.fuel_basket_rate_52w, 0.0)                      AS fuel_basket_rate_52w,
        COALESCE(d.distinct_depts_52w, 0)                          AS distinct_depts_52w,
        -- Smoothed log spend velocity (YoY same-season) used for behavioral clustering
        ROUND(
            GREATEST(
                LEAST(LN((m.y2_6m_sales + 25.0) / (m.y1_6m_sales + 25.0)), 2.5),
                -2.5
            ),
            4
        )                                                          AS yoy_velocity_log
    FROM dim_customers c
    JOIN mart_churn_status m ON c.household_key = m.household_key
    LEFT JOIN w52 w          ON c.household_key = w.household_key
    LEFT JOIN dept_div d     ON c.household_key = d.household_key
),
scored AS (
    SELECT
        *,
        -- Business-calibrated Recency score aligned with Step 2 thresholds
        CASE
            WHEN recency_days <= 3  THEN 5
            WHEN recency_days <= 10 THEN 4
            WHEN recency_days <= 21 THEN 3
            WHEN recency_days <= 60 THEN 2
            ELSE 1
        END                                                        AS r_score,
        NTILE(5) OVER (ORDER BY freq_52w ASC, household_key ASC)   AS f_score,
        NTILE(5) OVER (ORDER BY mon_52w ASC, household_key ASC)    AS m_score
    FROM base
)
SELECT
    *,
    (r_score + f_score + m_score)                                  AS rfm_total_score,
    CONCAT(r_score, f_score, m_score)                              AS rfm_code,
    CASE
        -- Priority 1: High historical/recent value customers showing Hard/At-Risk OR Silent Churn
        WHEN (m_score >= 4 OR y1_6m_sales >= 600.0)
         AND (recency_days > 21 OR churn_state_2d LIKE '3.%')
            THEN 'High-Value At-Risk (Priority Rescue)'
        -- Priority 2: Healthy top-tier loyalists (protect margin, avoid over-discounting)
        WHEN recency_days <= 21 AND f_score >= 4 AND m_score >= 4
            THEN 'Champions'
        -- Priority 3: Solid active repeat shoppers
        WHEN recency_days <= 21 AND (f_score >= 3 OR m_score >= 3)
            THEN 'Loyal Core'
        -- Priority 4: Active but low spend/frequency (upsell & basket-building)
        WHEN recency_days <= 21
            THEN 'Active Low-Spend (Upsell)'
        -- Priority 5: Low/mid value cooling down (22-60d inactive)
        WHEN recency_days BETWEEN 22 AND 60
            THEN 'Cooling Low-Mid Value'
        -- Priority 6: Hard lapsed low-value (>60d inactive; automated low-cost win-back only)
        ELSE 'Hibernating / Lost'
    END                                                            AS rfm_segment
FROM scored;
