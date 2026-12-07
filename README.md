# Customer Churn, Segmentation & Promotion ROI — Retail Analytics Project

An end-to-end Data Analyst portfolio project built on **Dunnhumby – The Complete Journey** (2.59M retail POS transactions across 2,500 households over 2 years), using **DuckDB (SQL)**, **Python (`pandas`, `scikit-learn`, `scipy`, `matplotlib`/`seaborn`)**, and **Power BI**.

> **Project Status:** Steps 1–3 completed (Data Audit & Clean Layer, EDA/Cohort/2D Churn Framework, RFM+ & K-Means Segmentation). Steps 4–6 (Real Campaign/Coupon Evaluation, A/B Test & ROI Simulation, Power BI Dashboard & Final Slides) in progress.

---

## Executive Highlights (Steps 1–3)

1. **Data Quality & Bias Controls (Step 1):**
   - **Zero revenue/coupon leakage** across cleaning (`$8,057,463.08` sales and `$42,611.54` manufacturer coupons reconciled 100% to `$0.01`).
   - Detected a **16-week panel ramp-up artifact** (active households climb from 88 in Week 1 to 1,309 in Week 16 before stabilizing at ~1,300–1,400 HH/week from Week 17) plus an incomplete 6-day Week 102.
   - Exposed severe **demographic selection bias**: only **32.04%** of households (`801 / 2,500`) have survey demographics, yet they spend **3.3x more** (median `$4,676` vs. `$1,397`) — handled via `LEFT JOIN` + `has_demographic` flag rather than dropping 68% of customers.
   - Isolated **24,962 gasoline rows** (`$633.96k`, recorded in milli-gallons) and preserved **4,955 zero-quantity basket coupon adjustments** (`$10,328.53`, ~24% of total manufacturer coupons).
   - Verified exact cost ownership to `$0.01`: **Retailer-funded discounts** (`$1,405,919.18`) vs. **Manufacturer-funded coupons** (`$42,611.54`).

2. **Two-Dimensional Churn Breakthrough (Step 2):**
   - Established data-driven Recency thresholds via **Inter-Purchase Time (P95 = 22d, P99 = 61d)** and an **Empirical Return Probability Curve** (90-day return probability breaks sharply after Day 60: `82.6% -> 67.5% -> 47.8%`).
   - Uncovered **Silent Churn (Share-of-Wallet Decay)** using same-season YoY comparison (`Weeks 76–101` vs. `Weeks 24–49`, removing seasonality & ramp-up):
     - **297 Silent Churn households** (still Active `<= 21d`, but spend dropped `>= 40%` YoY) account for **`-$221,793` in 6-month revenue loss** — **3.7x larger** than all **259 Hard Churned (`> 60d`) households** (`-$60,323`).
     - **Out-of-Time validation** (classified at Week 75 -> tracked Weeks 76–101) confirms Silent Churners do **not** self-recover (remaining ~40% below baseline), while Hard Lapsed households are **43x more likely** to have zero future spend (`17.2%` vs. `0.4%`).

3. **Two-Layer Customer Segmentation (Step 3):**
   - **SQL Business-Rule RFM+ (52-week rolling window, 6 segments):** Isolates **347 `High-Value At-Risk (Priority Rescue)` households** (`13.9%` of customers) driving **`-$297,859` in 6-month YoY bleed** (96.6% of all declining-segment losses), with a proven **17.0% historical coupon redemption rate** (vs. `0.0%` for `Hibernating / Lost`).
   - **Unsupervised K-Means Clustering (`K = 4`, Silhouette = `0.2952`, 4 features: `log(R, F, M)` + `YoY Spend Velocity`):** Separates mid-tier shoppers into two opposite trajectories — **`C2: Rising / Expanding` (`+$214.8k` YoY)** vs. **`C3: Slipping / Silent-Churn Risk` (`-$219.4k` YoY)** — cleanly aligning with SQL RFM+ segments in 2D PCA space.

---

## Key Visuals

| Time-Series Audit (Ramp-Up Detection) | Hard Churn vs. Silent Churn Impact |
| :---: | :---: |
| ![Ramp-Up Audit](reports/figures/01_panel_rampup_weekly.png) | ![Silent Churn](reports/figures/06_hard_vs_silent_churn_impact.png) |

| SQL RFM+ Segments & Revenue Bleed | K-Means Model Selection & PCA 2D |
| :---: | :---: |
| ![RFM Overview](reports/figures/07_rfm_segments_overview.png) | ![K-Means PCA](reports/figures/08_kmeans_selection_and_pca.png) |

---

## Repository Structure

```text
├── docs/
│   └── data_dictionary.md               # Schema, verified formulas & cleaning rules
├── notebooks/
│   ├── 01_data_audit_and_cleaning.ipynb # Step 1: Data audit, bias checks & clean layer
│   ├── 02_eda_cohort_and_churn_definition.ipynb # Step 2: Pareto, Cohort, IPT & 2D Churn
│   └── 03_rfm_and_kmeans_segmentation.ipynb     # Step 3: SQL RFM+, K-Means (K=4) & PCA
├── reports/
│   └── figures/                         # Publication-ready PNG charts (01–09)
├── scripts/
│   └── 01_run_audit.py                  # CLI script to build DuckDB & print audit report
├── sql/
│   ├── 01_build_database.sql            # Ingest raw CSVs into DuckDB (causal_data as VIEW)
│   ├── 02_data_audit.sql                # Data quality & referential integrity checks
│   ├── 03_clean_layer.sql               # Dimensions & cleaned basket/line fact tables
│   ├── 04_eda_cohort_churn.sql          # Cohort retention, IPT & 2D Churn marts
│   └── 05_rfm_segmentation.sql          # 52-week rolling RFM+ & action segments
├── data/
│   ├── raw/                             # (Ignored in Git) Dunnhumby CSVs from Kaggle
│   ├── processed/                       # (Ignored in Git) Local DuckDB database
│   └── powerbi/                         # Exported clean star-schema CSVs (Step 5)
├── requirements.txt
└── README.md
```

---

## How to Reproduce

1. Download **Dunnhumby – The Complete Journey** from Kaggle and extract the 8 CSV files into `data/raw/`.
2. Create a virtual environment and install dependencies:
   ```bash
   python -m venv .venv
   # Windows PowerShell
   .\.venv\Scripts\Activate.ps1
   pip install -r requirements.txt
   ```
3. Build the DuckDB database and run the initial audit:
   ```bash
   python scripts/01_run_audit.py
   ```
4. Execute notebooks in order (`notebooks/01_...` -> `02_...` -> `03_...`).

---

## Roadmap
- [x] **Step 1:** Project setup, DuckDB ingestion, Data Quality Audit & Clean Layer
- [x] **Step 2:** Business EDA, 4-Week Cohort Retention & Two-Dimensional Churn Framework
- [x] **Step 3:** 52-Week SQL RFM+ & K-Means Behavioral Segmentation
- [ ] **Step 4:** Real Campaign/Coupon Effectiveness (`TypeA/B/C`), A/B Test Design & Promotion ROI Simulation
- [ ] **Step 5:** Power BI Star-Schema Export & 3-Page Interactive Dashboard
- [ ] **Step 6:** Final Business Storytelling Polish & Interview Deck
