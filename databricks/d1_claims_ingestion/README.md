# D1 – Claims ingestion with dedup and late data

Load medical claims files as they arrive, keep every raw row in **bronze**, and build a clean **silver** table with **exactly one row per claim**, even when files arrive late, twice, or with new columns.

**Platform:** Databricks Free Edition (serverless, Unity Catalog, Delta Lake)
**Data:** [Synthea](https://synthea.mitre.org/) 1K sample, **synthetic patients only, no real patient data**
**Skills:** PySpark, Auto Loader, schema evolution, Delta Lake, `row_number()` dedup, `MERGE` upsert, data quality checks

---

## Architecture

```mermaid
flowchart LR
    A[Claims CSV files<br/>UC volume: raw.landing] -->|Auto Loader<br/>availableNow| B[(bronze.claims_stream<br/>all rows, typed,<br/>_source_file, _ingest_ts)]
    B -->|row_number per claim Id<br/>keep newest| C[dedup view]
    C -->|MERGE on Id<br/>update only if newer| D[(silver.claims<br/>1 row per claim)]
```

| Layer | Table | What it holds |
|---|---|---|
| Landing | `/Volumes/claims_lab/raw/landing/claims_stream/` | CSV files, one folder per arrival |
| Bronze | `claims_lab.bronze.claims_stream` | Every row ever received, typed, plus lineage columns |
| Silver | `claims_lab.silver.claims` | One row per claim `Id`, newest version |

---

## Notebooks

| Notebook | What it does |
|---|---|
| `01_bronze_claims` | Batch load: read CSV as strings, cast dates and money with `try_` functions, add `_source_file` and `_ingest_ts`, check for cast failures |
| `02_make_batches` | Split the claims file into 3 batches by service year, to simulate files arriving over time |
| `03_autoloader_bronze` | Auto Loader stream with checkpoint, schema hints and schema evolution |
| `04_silver_merge` | Dedup with `row_number()`, then `MERGE` into silver |

---

## Design choices

1. **Bronze keeps everything.** Duplicates and late rows stay in bronze, so I can always trace and replay. Cleaning happens in silver.
2. **Read as strings, cast on purpose.** No `inferSchema`. Dates and money use `try_to_timestamp` and `try_cast`, so one bad value becomes `null` instead of failing the job, and a check counts those nulls.
3. **Money is `DECIMAL(18,2)`, never float**, because floats round.
4. **Lineage on every row:** `_source_file` (from `_metadata.file_path`) and `_ingest_ts`. Any number can be traced back to its file.
5. **Auto Loader with a checkpoint** loads only new files. Trigger `availableNow`: load what's there, then stop (serverless-friendly, works like a scheduled batch).
6. **Schema evolution:** a new column stops the stream once, Auto Loader saves schema v1, and the restart loads it. `mergeSchema` lets the Delta table add the column. Schema changes are visible, never silent.
7. **Dedup + MERGE:** `row_number()` over claim `Id`, newest `_ingest_ts` first, keep `rn = 1`. `MERGE` updates only when the incoming row is newer, so the load is **idempotent** (safe to re-run).

---

## Data quality checks and results

| Check | Result |
|---|---|
| Claims in source file | **117,889** (1,163 patients) |
| Sum of batches = total | First run: **5,453 rows counted twice** (overlapping year filter). Fixed, then difference = **0** |
| Cast failures (null after cast minus empty in CSV) | **0** in every date and money column |
| Missing secondary payer | **103,727** claims (88%) have no secondary payer. Their nulls come from the source, not from the cast |
| Incremental load | Each new batch loaded once (79,697 → +26,105 → +12,087); earlier files never reloaded |
| Late file with new column | 100 old claims re-sent with `CLAIM_CHANNEL`; bronze holds **117,989** rows |
| Silver duplicates | **0** (`GROUP BY Id HAVING COUNT(*) > 1` returns no rows) |
| Newest version kept | **100** claims with `CLAIM_CHANNEL = 'portal'` in silver |
| MERGE idempotent | Run 1: **117,889 inserted**. Run 2: **0 inserted, 0 updated** |

---

## Trade-off: how long to wait for late data

This version dedups by reading the whole bronze table each run. That is simple and exact, but it gets slower as bronze grows.

In a non-stop stream, the usual choice is a **watermark** (for example `dropDuplicatesWithinWatermark`): remember claim IDs only for a set time, such as 48 hours.

- **Longer wait:** catches more late data, uses more memory and state
- **Shorter wait:** faster and cheaper, but very late duplicates can get through

A good middle ground: a watermark in the stream, plus the `MERGE` on the business key as a final safety net in silver.

---

## Lessons learned

- **Sum of parts = total.** A boundary bug (`>= '2019'` overlapping `BETWEEN '2015' AND '2019'`) created 5,453 duplicates with no error. A one-line check found it.
- **Checkpoint and table belong together.** If you rename or drop the table, reset the checkpoint too, or Auto Loader skips files it thinks it already loaded.
- **A job can succeed and load nothing.** `pathGlobFilter` with subfolders matched no files. Putting the pattern in the path (`.../*/*.csv`) fixed it. Always check row counts, not just errors.
- **Use `_metadata.file_path`**, not `input_file_name()`, on Unity Catalog serverless.
- **`withColumn` returns a new DataFrame.** Always assign the result.
- **null + number = null.** Use `coalesce` for optional amounts.

---

## How to run

1. Upload the Synthea CSVs to `/Volumes/claims_lab/raw/landing/synthea/`
2. Run `01_bronze_claims` (batch bronze)
3. Run `02_make_batches`, then `03_autoloader_bronze`
4. Copy `claims_waiting/batch_02` and `batch_03` into `claims_stream/` and re-run `03` to see incremental loads
5. Run `04_silver_merge`

## Next steps

- Streaming dedup with a watermark
- Data quality rules with pipeline expectations (project D2)
- Schedule as a Databricks Job with retries and alerts (project D6)
