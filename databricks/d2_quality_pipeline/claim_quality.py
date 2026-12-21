from pyspark import pipelines as dp
from pyspark.sql import functions as F

LANDING = "/Volumes/claims_lab/raw/landing/claims_stream"

# ---------- BRONZE: every row, as it arrived ----------
@dp.table(comment="Raw claims from CSV files. Every row is kept.")
def bronze_claims():
    return (
        spark.readStream.format("cloudFiles")
        .option("cloudFiles.format", "csv")
        .option("header", True)
        .option("cloudFiles.schemaHints",
                "SERVICEDATE TIMESTAMP, OUTSTANDING1 DECIMAL(18,2), OUTSTANDING2 DECIMAL(18,2), OUTSTANDINGP DECIMAL(18,2)")
        .load(f"{LANDING}/*/*.csv")
        .withColumn("_source_file", F.col("_metadata.file_path"))
        .withColumn("_ingest_ts", F.current_timestamp())
    )

# ---------- Quality rules (one place, used twice) ----------
rules = {
    "has_patient":         "PATIENTID IS NOT NULL",
    "date_not_in_future":  "SERVICEDATE <= current_timestamp()",
    "non_negative_amount": "OUTSTANDING1 >= 0",
}
quarantine_rules = "NOT({0})".format(" AND ".join(rules.values()))

# ---------- SILVER flagged: WARN + FAIL, and a quarantine flag ----------
@dp.table(comment="All claims with a quality flag.")
@dp.expect_all(rules)                                     # WARN: count failures, keep rows
@dp.expect_or_fail("has_claim_id", "Id IS NOT NULL")      # FAIL: stop the pipeline if broken
def silver_claims_flagged():
    return (
        spark.readStream.table("bronze_claims")
        .withColumn("is_quarantined", F.expr(quarantine_rules))
    )

# ---------- SILVER valid: good rows only, plus a DROP rule ----------
@dp.table(comment="Claims that passed all rules.")
@dp.expect_or_drop("has_provider", "PROVIDERID IS NOT NULL")   # DROP: remove these rows
def silver_claims_valid():
    return (
        spark.readStream.table("silver_claims_flagged")
        .filter("NOT is_quarantined")
        .drop("is_quarantined")
    )

# ---------- QUARANTINE: bad rows, kept for review ----------
@dp.table(comment="Claims that failed a rule. Kept for review.")
def silver_claims_quarantine():
    return spark.readStream.table("silver_claims_flagged").filter("is_quarantined")