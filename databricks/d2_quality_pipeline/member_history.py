from pyspark import pipelines as dp
from pyspark.sql import functions as F

# Raw change events, as they arrive
@dp.table(comment="Member change events (insert, update, delete).")
def member_cdc_raw():
    return (
        spark.readStream.format("cloudFiles")
        .option("cloudFiles.format", "csv")
        .option("header", True)
        .option("cloudFiles.schemaHints", "change_ts TIMESTAMP")
        .load("/Volumes/claims_lab/raw/landing/member_cdc/*/*.csv")
        .select("member_id", "FIRST", "LAST", "CITY", "STATE", "ZIP", "operation", "change_ts")
    )

# SCD Type 1: current state only
dp.create_streaming_table("members_current")
dp.create_auto_cdc_flow(
    target="members_current",
    source="member_cdc_raw",
    keys=["member_id"],                               # which row is "the same member"
    sequence_by=F.col("change_ts"),                   # which event is newer
    apply_as_deletes=F.expr("operation = 'DELETE'"),  # which events mean "remove"
    except_column_list=["operation"],                 # don't store this helper column
    stored_as_scd_type=1,
)

# SCD Type 2: full history with start and end dates
dp.create_streaming_table("members_history")
dp.create_auto_cdc_flow(
    target="members_history",
    source="member_cdc_raw",
    keys=["member_id"],
    sequence_by=F.col("change_ts"),
    apply_as_deletes=F.expr("operation = 'DELETE'"),
    except_column_list=["operation"],
    stored_as_scd_type=2,
)