# G1 – BigQuery claims warehouse and 30-day return model

Model claims data in BigQuery, define an honest **30-day return-to-acute-care** label, and train a baseline ML model with **BigQuery ML**, all in SQL, without moving data out of the warehouse.

**Platform:** Google Cloud: BigQuery, BigQuery ML, BigQuery Python client
**Data:** [Synthea](https://synthea.mitre.org/) 1K sample, **synthetic patients only, no real patient data**
**Skills:** warehouse modeling, partitioning and clustering, window functions, label design, feature engineering, leakage control, BigQuery ML, model evaluation

---

## Architecture

```mermaid
flowchart LR
    A[Synthea CSVs<br/>Cloud Storage] -->|bq load| B[(Raw tables<br/>claims, encounters, patients)]
    B --> C[(fct_claims<br/>partitioned by month,<br/>clustered)]
    B --> D[(inpatient_stays<br/>index visits + return_30d label)]
    D --> E[(readmit_features<br/>Python client)]
    E --> F[(readmit_model_input<br/>cleaned, split by patient)]
    F --> G[BigQuery ML<br/>logistic regression]
    G --> H[ML.EVALUATE<br/>ML.GLOBAL_EXPLAIN]
```

## Files

| File | What it does |
|---|---|
| `01_fct_claims.sql` | Claims fact table: snake_case names, `NUMERIC` money, partitioned by month, clustered by patient and provider |
| `02_window_queries.sql` | 10 practice queries with window functions |
| `02b_label.sql` | The 4 versions of the return label, with the reason for each change |
| `03_build_features.py` | Builds the feature table with the BigQuery Python client and explores it in pandas |
| `04_bqml_model.sql` | Model input, train/test split, BigQuery ML model, baseline, evaluation |

---

## Part 1: Claims warehouse

**`fct_claims`** (117,889 claims, 1,163 patients)

- **Money as `NUMERIC`**, not `FLOAT64` (autodetect chose float; money must be exact). `SAFE_CAST` turns bad values into NULL instead of failing.
- **Partitioned by month, not day.** Synthea dates go back many decades, and BigQuery limits the number of partitions per table. Monthly partitions fit the date range.
- **Clustered by `patient_id`, `provider_id`**, the most common filters.
- **Partition pruning:** a query filtered to one year scans less data than an unfiltered one (checked with the dry-run estimate). At 117K rows the gain is small; on a real claims warehouse it is the main cost control.

**10 window-function queries:** running count per patient, provider ranking (`RANK` vs `DENSE_RANK` vs `ROW_NUMBER`), latest claim per patient (`QUALIFY`), days since previous claim (`LAG`), next claim within 30 days (`LEAD`), month-over-month change (CTE + `LAG`), top 3 diagnoses per year, share of total (`SUM() OVER ()`), and a 7-day moving average with missing days filled in.

---

## Part 2: Label design, the main lesson

Encounters: 61,459 total, including **1,728 inpatient stays** and **2,168 emergency visits**.

| Version | Definition | Index visits | Positives | Rate |
|---|---|---|---|---|
| 1 | Any inpatient stay → next inpatient admission within 30 days | 1,720 | 646 | **37.6%** |
| 2 | Version 1, excluding same-day transfers and planned stays | 1,720 | 15 | **0.9%** |
| 3 | Unplanned inpatient stay → unplanned inpatient **or ED** visit within 1–30 days | 586 | 17 | **2.9%** |
| **4 (final)** | **Unplanned inpatient or ED visit** → unplanned inpatient or ED visit within 1–30 days | **2,740** | **289** | **10.5%** |

**Why version 1 was wrong.** 37.6% is far above the usual US hospital readmission rate (about 14%). Investigation showed:

- **251** "readmissions" started on the **same day** as discharge: one episode (transfer or split record), not a readmission.
- **316** of the 384 readmissions at 8–30 days fell on **days 27–30**: a monthly schedule. Real readmissions cluster in the first days after discharge.
- **344** of them came from just **17 patients**, all "Encounter for problem" with no reason recorded: planned series. Another **23** were breast cancer stays (planned treatment).
- In total, about **88%** of version 1's readmissions were not real readmissions.

**Why versions 2 and 3 were not used.** The honest label left only 15–17 positives: too few to train or test a model (the test set would hold about 3). Version 4 widens the outcome to a recognized broader measure, **return to acute care** (inpatient or ED), which gives 289 positives.

**Rules in the final label:**
- **Planned stays** (flagged by a heuristic: "Encounter for problem" with no reason, rehabilitation, cancer-related) are excluded as index visits and as outcomes. Real projects would use the CMS planned readmission algorithm.
- **1–30 days** after discharge: same-day visits are not counted.
- **Right-censoring:** visits discharged in the last 30 days of the data are dropped, because their outcome cannot be known yet.
- `EXISTS` checks **all** visits in the window, not only the next one, so a planned stay cannot hide a real return.

---

## Part 3: Features

Built in BigQuery and pulled into pandas with the Python client. Only information from **before** the visit is used (no leakage).

| Feature | Description |
|---|---|
| `encounter_class` | inpatient or emergency |
| `age`, `gender` | from patients |
| `los_hours_capped` | length of stay, capped at 720 hours |
| `log_cost` | `LN(1 + total claim cost)` |
| `prior_acute_1y` | inpatient + ED visits in the past year |
| `prior_visits_1y` | all visits in the past year |

**Findings:**
- **Prior acute visits:** return rate 2.5% (none) → 5.3% (1) → 7.7% (2–3) → **50.4% (4+)**
- **Age:** 1.6% (0–18), 1.7% (18–40), 4.8% (40–65), **31.5% (65+)**
- **Visit type:** 12.6% after ED visits, 2.9% after hospital stays

**Data issues fixed before modeling:** length of stay up to 119,256 hours (about 13.6 years) → capped at 720; cost from $0 to $873,646 → log.

---

## Part 4: Model and results

**Train/test split by patient**, not by row: `MOD(ABS(FARM_FINGERPRINT(patient_id)), 10) < 8` sends about 80% of **patients** to training. All visits of one patient stay on one side, so the model is tested on patients it never saw. The split is repeatable.

**Model:** BigQuery ML `LOGISTIC_REG`, `auto_class_weights = TRUE` (rare label), `data_split_method = 'NO_SPLIT'` (own split).

**Test results (unseen patients):**

| Model | Features | ROC AUC | Precision | Recall |
|---|---|---|---|---|
| Baseline | `prior_acute_1y` only | 0.873 | 0.66 | 0.87 |
| **Full model** | all 7 | **0.915** | **0.65** | **0.90** |

Accuracy (0.87) is not used: always predicting "no return" already scores about 90%.

**Feature importance (`ML.GLOBAL_EXPLAIN`):** age 0.35, prior_visits_1y 0.31, prior_acute_1y 0.29, gender 0.26, encounter_class 0.26, log_cost 0.15, los_hours_capped 0.04.

**Interpretation:**
- **Most of the signal is prior utilization.** One feature already reaches 0.873 AUC; the full model adds +0.04 and catches 90% of returns.
- For a care-management team, a simple rule on prior acute visits is cheap, easy to explain, and almost as good.
- **0.915 is higher than real readmission models** (often 0.65–0.80). Synthetic patients follow more regular patterns than real ones, so I would expect lower numbers on real claims.

---

## Limitations

- **Synthetic data, 1,163 patients.** Patterns are cleaner than real life, and the sample is small (about 60 positives in the test set), so the AUC can move a few points by chance.
- **Planned-stay flag is a heuristic** found from the data, not the official CMS algorithm.
- **Gender has high importance.** In a real model this needs a fairness check (for example recall by gender) before use.
- Logistic regression only; no tuning yet.

## Lessons learned

- **Question surprising numbers before modeling.** A 37.6% readmission rate led to four label versions; the label mattered more than the model.
- **Always compare with a simple baseline.**
- **Split by patient**, not by row, when a patient has many rows.
- **Watch out for right-censoring** at the end of the data.
- SQL details: `ROWS` is a reserved word; `QUALIFY` filters window results; "aggregate first, then compare" needs a CTE; fill missing days before a moving average; check the data's date range before hard-coding dates.

## Next steps

- G3: custom training (XGBoost) on Vertex AI and comparison with this BigQuery ML model
- Fairness check by gender and age group
- Generate more Synthea patients (10K+) to test the strict readmission label (version 2)