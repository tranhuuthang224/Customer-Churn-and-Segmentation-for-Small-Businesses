-- ============================================================================
-- 01_build_database.sql
-- Purpose : Load Dunnhumby "The Complete Journey" raw CSVs into DuckDB.
-- Usage   : Run from project root directory against data/processed/dunnhumby.duckdb
-- Notes   : causal_data.csv (~696 MB) is mounted as a VIEW to avoid duplicating
--           large raw data on disk while keeping full SQL queryability.
-- ============================================================================

CREATE OR REPLACE TABLE raw_transactions AS
SELECT * FROM read_csv_auto('data/raw/transaction_data.csv', HEADER = TRUE);

CREATE OR REPLACE TABLE raw_products AS
SELECT * FROM read_csv_auto('data/raw/product.csv', HEADER = TRUE);

CREATE OR REPLACE TABLE raw_demographics AS
SELECT * FROM read_csv_auto('data/raw/hh_demographic.csv', HEADER = TRUE);

CREATE OR REPLACE TABLE raw_campaign_desc AS
SELECT * FROM read_csv_auto('data/raw/campaign_desc.csv', HEADER = TRUE);

CREATE OR REPLACE TABLE raw_campaign_table AS
SELECT * FROM read_csv_auto('data/raw/campaign_table.csv', HEADER = TRUE);

CREATE OR REPLACE TABLE raw_coupon AS
SELECT * FROM read_csv_auto('data/raw/coupon.csv', HEADER = TRUE);

CREATE OR REPLACE TABLE raw_coupon_redempt AS
SELECT * FROM read_csv_auto('data/raw/coupon_redempt.csv', HEADER = TRUE);

-- Mount 696 MB causal_data as a lazy VIEW (zero extra storage)
CREATE OR REPLACE VIEW raw_causal_data AS
SELECT * FROM read_csv_auto('data/raw/causal_data.csv', HEADER = TRUE);
