-- ============================================================================
-- 04_eda_cohort_churn.sql
-- Purpose : Build analytical marts for Step 2:
--           1. mart_cohort_retention  (4-week cohort retention for Cohorts 1-5)
--           2. mart_customer_ipt      (Inter-Purchase Time stats per household)
--           3. mart_churn_status      (Two-dimensional Churn framework at end of
--              stable full-panel window DAY 705 / Week 101:
--              - Dimension 1: Recency (Active <=21d, At-Risk 22-60d, Hard Lapsed >60d)
--              - Dimension 2: YoY Same-Season Spend Velocity (Weeks 76-101 vs 24-49)
--                to capture Silent Churn / Share-of-Wallet Decay)
-- ============================================================================

-- 1. Cohort Retention Mart (4-week periods, main panel cohorts 1..5 covering 99.5% HH)
CREATE OR REPLACE TABLE mart_cohort_retention AS
WITH hh_cohort AS (
    SELECT
        household_key,
        CAST(FLOOR((first_week - 1) / 4.0) AS INTEGER) + 1 AS cohort_period
    FROM dim_customers
    WHERE CAST(FLOOR((first_week - 1) / 4.0) AS INTEGER) + 1 <= 5
),
cohort_sizes AS (
    SELECT cohort_period, COUNT(*) AS cohort_size
    FROM hh_cohort
    GROUP BY cohort_period
),
period_activity AS (
    SELECT
        c.cohort_period,
        f.period_4wk - c.cohort_period AS period_index,
        COUNT(DISTINCT f.household_key) AS active_hh,
        ROUND(SUM(f.basket_sales), 2)   AS period_sales
    FROM fact_baskets f
    JOIN hh_cohort c ON f.household_key = c.household_key
    WHERE f.period_4wk <= 25 -- Full 4-week periods up to Week 100 (excludes partial W101-102)
    GROUP BY 1, 2
),
base_sales AS (
    -- Use period_index = 4 (post ramp-up baseline) or period_index = 0 for spend index
    SELECT cohort_period, period_sales AS p0_sales
    FROM period_activity
    WHERE period_index = 0
)
SELECT
    a.cohort_period,
    s.cohort_size,
    a.period_index,
    a.active_hh,
    ROUND(100.0 * a.active_hh / s.cohort_size, 2) AS retention_rate_pct,
    a.period_sales,
    ROUND(a.period_sales / NULLIF(a.active_hh, 0), 2) AS sales_per_active_hh,
    ROUND(100.0 * a.period_sales / NULLIF(b.p0_sales, 0), 1) AS sales_index_vs_p0
FROM period_activity a
JOIN cohort_sizes s ON a.cohort_period = s.cohort_period
JOIN base_sales b   ON a.cohort_period = b.cohort_period
WHERE a.period_index BETWEEN 0 AND 20
ORDER BY a.cohort_period, a.period_index;

-- 2. Household Inter-Purchase Time (IPT) Mart
CREATE OR REPLACE TABLE mart_customer_ipt AS
WITH visit_days AS (
    SELECT DISTINCT household_key, day
    FROM fact_baskets
    WHERE day <= 705 -- Snapshot at end of complete Week 101
),
gaps AS (
    SELECT
        household_key,
        day,
        day - LAG(day) OVER (PARTITION BY household_key ORDER BY day) AS gap_days
    FROM visit_days
)
SELECT
    household_key,
    COUNT(*)                                       AS active_shopping_days,
    COUNT(gap_days)                                AS num_gaps,
    ROUND(AVG(gap_days), 2)                        AS mean_ipt_days,
    ROUND(MEDIAN(gap_days), 2)                     AS median_ipt_days,
    ROUND(QUANTILE_CONT(gap_days, 0.75), 2)        AS p75_ipt_days,
    ROUND(QUANTILE_CONT(gap_days, 0.90), 2)        AS p90_ipt_days,
    MAX(gap_days)                                  AS max_ipt_days
FROM gaps
GROUP BY household_key;

-- 3. Two-Dimensional Churn Status Mart (Snapshot = DAY 705, all 2,500 HH preserved)
CREATE OR REPLACE TABLE mart_churn_status AS
WITH snap_recency AS (
    SELECT
        household_key,
        MIN(day)                                   AS first_day_to_705,
        MAX(day)                                   AS last_day_to_705,
        705 - MAX(day)                             AS recency_days,
        COUNT(DISTINCT BASKET_ID)                  AS total_baskets_to_705,
        ROUND(SUM(basket_sales), 2)                AS total_sales_to_705
    FROM fact_baskets
    WHERE day <= 705
    GROUP BY household_key
),
y1_same_season AS (
    -- Baseline 26 weeks inside stable period: Weeks 24..49 (182 days)
    SELECT
        household_key,
        COUNT(DISTINCT BASKET_ID)                  AS y1_6m_baskets,
        ROUND(SUM(basket_sales), 2)                AS y1_6m_sales
    FROM fact_baskets
    WHERE week_no BETWEEN 24 AND 49
    GROUP BY household_key
),
y2_same_season AS (
    -- Recent 26 weeks exact same season 1 year later: Weeks 76..101 (182 days)
    SELECT
        household_key,
        COUNT(DISTINCT BASKET_ID)                  AS y2_6m_baskets,
        ROUND(SUM(basket_sales), 2)                AS y2_6m_sales
    FROM fact_baskets
    WHERE week_no BETWEEN 76 AND 101
    GROUP BY household_key
),
combined AS (
    SELECT
        c.household_key,
        c.has_demographic,
        COALESCE(s.recency_days, 705)              AS recency_days,
        COALESCE(s.total_baskets_to_705, 0)        AS total_baskets_to_705,
        COALESCE(s.total_sales_to_705, 0.0)        AS total_sales_to_705,
        COALESCE(i.median_ipt_days, NULL)          AS median_ipt_days,
        COALESCE(i.p90_ipt_days, NULL)             AS p90_ipt_days,
        COALESCE(y1.y1_6m_baskets, 0)              AS y1_6m_baskets,
        COALESCE(y1.y1_6m_sales, 0.0)              AS y1_6m_sales,
        COALESCE(y2.y2_6m_baskets, 0)              AS y2_6m_baskets,
        COALESCE(y2.y2_6m_sales, 0.0)              AS y2_6m_sales,
        ROUND(COALESCE(y2.y2_6m_sales, 0.0) - COALESCE(y1.y1_6m_sales, 0.0), 2) AS yoy_6m_sales_delta,
        CASE
            WHEN COALESCE(y1.y1_6m_sales, 0.0) > 0
            THEN ROUND(100.0 * (COALESCE(y2.y2_6m_sales, 0.0) - y1.y1_6m_sales) / y1.y1_6m_sales, 2)
            ELSE NULL
        END AS yoy_6m_sales_pct_change,
        CASE
            WHEN COALESCE(i.median_ipt_days, 0) > 0
            THEN ROUND(COALESCE(s.recency_days, 705) / i.median_ipt_days, 2)
            ELSE NULL
        END AS recency_to_ipt_ratio
    FROM dim_customers c
    LEFT JOIN snap_recency s     ON c.household_key = s.household_key
    LEFT JOIN mart_customer_ipt i ON c.household_key = i.household_key
    LEFT JOIN y1_same_season y1  ON c.household_key = y1.household_key
    LEFT JOIN y2_same_season y2  ON c.household_key = y2.household_key
)
SELECT
    *,
    CASE
        WHEN recency_days > 60 THEN 'Hard Churned (>60d)'
        WHEN recency_days BETWEEN 22 AND 60 THEN 'Recency At-Risk (22-60d)'
        ELSE 'Active (<=21d)'
    END AS recency_status,
    CASE
        WHEN recency_days > 60 THEN '1. Hard Churned (>60d)'
        WHEN recency_days BETWEEN 22 AND 60 THEN '2. Recency At-Risk (22-60d)'
        WHEN y1_6m_sales > 0 AND yoy_6m_sales_pct_change <= -40.0 THEN '3. Silent Churn (Active, Drop >=40% YoY)'
        WHEN y1_6m_sales > 0 AND yoy_6m_sales_pct_change < -15.0  THEN '4. Mild Spend Decline (-15% to -40%)'
        WHEN y1_6m_sales = 0 THEN '6. New / Reactivated (No Y1 Baseline)'
        ELSE '5. Healthy / Growing Active'
    END AS churn_state_2d,
    CASE
        WHEN recency_days > 60
          OR (recency_days BETWEEN 22 AND 60)
          OR (y1_6m_sales > 0 AND yoy_6m_sales_pct_change <= -40.0)
        THEN TRUE
        ELSE FALSE
    END AS is_priority_retention_target
FROM combined;
