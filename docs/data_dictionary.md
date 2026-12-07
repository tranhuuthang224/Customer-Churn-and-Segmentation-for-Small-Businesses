# Data Dictionary & Cleaning Specification — Dunnhumby Retail Retention Project

## 1. Raw Source Tables (`data/raw/`)
Source: **Dunnhumby – The Complete Journey** (2-year household grocery transaction history, Days 1–711, Weeks 1–102).

| Table | Rows | Grain | Notes |
|---|---:|---|---|
| `raw_transactions` | 2,595,732 | `(BASKET_ID, PRODUCT_ID)` | Core POS line items (`SALES_VALUE`, `RETAIL_DISC`, `COUPON_DISC`, `COUPON_MATCH_DISC`) |
| `raw_products` | 92,353 | `PRODUCT_ID` | Product hierarchy (`DEPARTMENT`, `COMMODITY_DESC`, `SUB_COMMODITY_DESC`, `BRAND`) |
| `raw_demographics` | 801 | `household_key` | Loyalty survey demographics (**32.04% coverage**, strong selection bias) |
| `raw_campaign_desc` | 30 | `CAMPAIGN` | Campaign metadata (`TypeA`, `TypeB`, `TypeC`, `START_DAY`, `END_DAY`) |
| `raw_campaign_table` | 7,208 | `(household_key, CAMPAIGN)` | Targeted households per campaign (1,584 unique HH) |
| `raw_coupon` | 124,548 | `(COUPON_UPC, PRODUCT_ID, CAMPAIGN)` | Product-level coupon mapping |
| `raw_coupon_redempt` | 2,318 | `(household_key, DAY, COUPON_UPC, CAMPAIGN)` | Observed coupon redemptions (434 unique HH) |
| `raw_causal_data` (VIEW) | ~36.8M | `(PRODUCT_ID, STORE_ID, WEEK_NO)` | In-store display & mailer exposure (~696 MB, mounted as DuckDB VIEW) |

---

## 2. Clean Analytics Layer (`data/processed/dunnhumby.duckdb`)

Created by `sql/03_clean_layer.sql`.

### Verified Financial Formulas
Verified against exact shelf prices to `$0.01` across sampled baskets:
- `retailer_discount` = `ABS(retail_disc) + ABS(coupon_match_disc)` *(Cost borne by the retailer)*
- `mfg_coupon_discount` = `ABS(coupon_disc)` *(Discount funded by product manufacturer)*
- `shelf_value` = `sales_value + retailer_discount` *(Original shelf price before retailer promotions)*
- `customer_paid` = `GREATEST(sales_value + coupon_disc, 0.0)` *(Net out-of-pocket cash paid by customer)*

### Key Cleaning & Modeling Decisions
1. **Panel Ramp-Up Period (`is_stable_period`):** Weeks 1–16 represent panel onboarding (active households climb from 88 in Week 1 to 1,309 in Week 16 before stabilizing at ~1,300–1,400 HH/week from Week 17). Week 1 has 5 days and Week 102 has 6 days. Flagged via `is_stable_period = (WEEK_NO BETWEEN 17 AND 101)`.
2. **Demographic Selection Bias (`has_demographic`):** Households with demographics (32%) spend ~3.3x more (median `$4,676` vs `$1,397`) than those without. Always `LEFT JOIN` to preserve all 2,500 households; missing fields are imputed as `'Unknown'`.
3. **Fuel Quantity Anomaly (`is_fuel_product`):** Gasoline SKUs (`KIOSK-GAS` / `GASOLINE-REG UNLEADED`, 24,962 rows) record `QUANTITY` in milli-gallons (e.g., `8007` = `8.007` gallons). Flagged and converted to gallons (`adjusted_quantity = QUANTITY / 1000`) while keeping `$633,957.26` (~7.87%) fuel revenue intact and excluding fuel from `grocery_units`.
4. **Zero-Quantity Rows (`line_type`):**
   - Excluded **9,470** `pure_zero_void` rows (`QUANTITY=0, SALES_VALUE=0, all rounded discounts=0`) -> `$0.00` revenue/coupon impact.
   - Preserved **4,955** `coupon_adjustment` rows carrying **`$10,328.53`** (~24% of total manufacturer coupons).
   - Preserved **4,451** `free_promo_item` rows (`QUANTITY > 0, SALES_VALUE = 0`) representing BOGO / 100%-off promotional items.

---

## 3. Step 2 Analytical Marts (`sql/04_eda_cohort_churn.sql`)

| Table | Rows | Grain | Purpose |
|---|---:|---|---|
| `mart_cohort_retention` | 105 | `(cohort_period, period_index)` | 4-week customer retention & spend per active HH for main panel cohorts P1–P5 (99.5% of HH) across Periods 0–20 |
| `mart_customer_ipt` | 2,500 | `household_key` | Household Inter-Purchase Time (mean, median, P75, P90, max days between unique shopping days up to DAY 705) |
| `mart_churn_status` | 2,500 | `household_key` | Two-dimensional Churn classification at end of stable period (`DAY 705` / Week 101), combining Recency (`<=21d`, `22-60d`, `>60d`) and YoY same-season Spend Velocity (`Weeks 76–101` vs. `Weeks 24–49`) |

---

## 4. Step 3 Segmentation Marts (`sql/05_rfm_segmentation.sql` & Notebook 03)

| Table | Rows | Grain | Purpose |
|---|---:|---|---|
| `mart_rfm_features` | 2,500 | `household_key` | 52-week rolling RFM+ metrics (`Weeks 50–101`), promo sensitivity, department breadth, `yoy_velocity_log`, and 6 transparent business-rule segments (`rfm_segment`) |
| `mart_customer_segments` | 2,500 | `household_key` | Master customer segmentation table enriching `mart_rfm_features` with K-Means behavioral clusters (`K=4`, Silhouette = 0.2952), 2D PCA coordinates (`pca_1`, `pca_2`), and `recommended_action` playbook |
