"""
01_run_audit.py
Build DuckDB database from Dunnhumby raw CSVs and run comprehensive Data Quality Audit.
"""
from pathlib import Path
import duckdb
import pandas as pd

pd.set_option("display.max_columns", 30)
pd.set_option("display.width", 140)

ROOT = Path(__file__).resolve().parent.parent
DB_PATH = ROOT / "data" / "processed" / "dunnhumby.duckdb"
SQL_BUILD = ROOT / "sql" / "01_build_database.sql"
SQL_AUDIT = ROOT / "sql" / "02_data_audit.sql"


def split_sql_statements(sql_text: str) -> list[str]:
    statements = []
    current = []
    for line in sql_text.splitlines():
        stripped = line.strip()
        if stripped.startswith("--") or stripped == "":
            continue
        current.append(line)
        if stripped.endswith(";"):
            statements.append("\n".join(current))
            current = []
    if current:
        statements.append("\n".join(current))
    return statements


def main() -> None:
    DB_PATH.parent.mkdir(parents=True, exist_ok=True)
    con = duckdb.connect(str(DB_PATH))

    print(f"[1/2] Building DuckDB database at: {DB_PATH}")
    build_sql = SQL_BUILD.read_text(encoding="utf-8")
    con.execute(build_sql)
    print("      Database build complete.\n")

    print("[2/2] Running Data Quality Audit queries...")
    audit_sql = SQL_AUDIT.read_text(encoding="utf-8")
    statements = split_sql_statements(audit_sql)

    titles = [
        "1. Table Row Counts Overview",
        "2. Transaction Coverage & Time Span",
        "3. Anomaly & Sign-Convention Checks on Transactions",
        "4. Duplicate Check at Grain (BASKET_ID, PRODUCT_ID)",
        "5. Referential Integrity & Coverage Across Dimensions",
        "6. Zero-Quantity / Zero-Sales / High-Quantity (e.g. Fuel) Outliers",
        "7. Campaign Types Summary",
    ]

    for idx, stmt in enumerate(statements):
        title = titles[idx] if idx < len(titles) else f"Query {idx + 1}"
        print("=" * 90)
        print(title)
        print("=" * 90)
        df = con.execute(stmt).fetchdf()
        print(df.to_string(index=False))
        print()

    # Additional quick check: positive RETAIL_DISC details & shelf price check
    print("=" * 90)
    print("8. Sample Rows with Positive RETAIL_DISC or SALES_VALUE = 0")
    print("=" * 90)
    sample_pos_disc = con.execute("""
        SELECT t.household_key, t.BASKET_ID, t.DAY, t.PRODUCT_ID, p.DEPARTMENT, p.COMMODITY_DESC,
               t.QUANTITY, t.SALES_VALUE, t.RETAIL_DISC, t.COUPON_DISC, t.COUPON_MATCH_DISC
        FROM raw_transactions t
        LEFT JOIN raw_products p ON t.PRODUCT_ID = p.PRODUCT_ID
        WHERE t.RETAIL_DISC > 0
        LIMIT 10
    """).fetchdf()
    print("-- Positive RETAIL_DISC sample:")
    print(sample_pos_disc.to_string(index=False))

    print("\n-- Fuel / High-Quantity sample (QUANTITY > 100):")
    sample_fuel = con.execute("""
        SELECT t.household_key, t.BASKET_ID, t.DAY, t.PRODUCT_ID, p.DEPARTMENT, p.COMMODITY_DESC,
               t.QUANTITY, t.SALES_VALUE, t.RETAIL_DISC
        FROM raw_transactions t
        LEFT JOIN raw_products p ON t.PRODUCT_ID = p.PRODUCT_ID
        WHERE t.QUANTITY > 100
        LIMIT 10
    """).fetchdf()
    print(sample_fuel.to_string(index=False))

    print("\n-- Weekly transaction count check (ramp-up period check for Week 1..20):")
    weekly = con.execute("""
        SELECT WEEK_NO,
               MIN(DAY) AS min_day,
               MAX(DAY) AS max_day,
               COUNT(DISTINCT household_key) AS active_hh,
               COUNT(DISTINCT BASKET_ID) AS baskets,
               ROUND(SUM(SALES_VALUE), 2) AS sales
        FROM raw_transactions
        WHERE WEEK_NO <= 20 OR WEEK_NO >= 98
        GROUP BY WEEK_NO
        ORDER BY WEEK_NO
    """).fetchdf()
    print(weekly.to_string(index=False))

    con.close()


if __name__ == "__main__":
    main()
