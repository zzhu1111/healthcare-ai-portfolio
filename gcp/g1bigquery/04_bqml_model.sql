-- Step 1: Model input table: clean + split (10 min)

CREATE OR REPLACE TABLE claims_lab.readmit_model_input AS
SELECT
  encounter_id,
  patient_id,
  encounter_class,
  age,
  gender,
  LEAST(los_hours, 720)          AS los_hours_capped,   -- cap at 30 days: removes the 13-year "stay"
  LN(1 + stay_cost)              AS log_cost,           -- log: tames the $0 to $873K range
  prior_acute_1y,
  prior_visits_1y,
  CAST(return_30d AS INT64)      AS label,              -- 1 = returned, 0 = did not
  IF(MOD(ABS(FARM_FINGERPRINT(patient_id)), 10) < 8, 'TRAIN', 'TEST') AS split
FROM claims_lab.readmit_features
WHERE age IS NOT NULL;

SELECT split, COUNT(*) AS visits, COUNT(DISTINCT patient_id) AS patients,
       SUM(label) AS positives, ROUND(AVG(label) * 100, 1) AS pct
FROM claims_lab.readmit_model_input
GROUP BY split;

CREATE OR REPLACE MODEL claims_lab.readmit_lr
OPTIONS (
  model_type        = 'LOGISTIC_REG',
  input_label_cols  = ['label'],
  auto_class_weights = TRUE,          -- rare label: give the 1s more weight
  data_split_method = 'NO_SPLIT',     -- we made our own split by patient
  enable_global_explain = TRUE
) AS
SELECT encounter_class, age, gender, los_hours_capped, log_cost,
       prior_acute_1y, prior_visits_1y, label
FROM claims_lab.readmit_model_input
WHERE split = 'TRAIN';

SELECT *
FROM ML.EVALUATE(
  MODEL claims_lab.readmit_lr,
  (SELECT * FROM claims_lab.readmit_model_input WHERE split = 'TEST')
);

CREATE OR REPLACE MODEL claims_lab.readmit_baseline
OPTIONS (model_type = 'LOGISTIC_REG', input_label_cols = ['label'],
         auto_class_weights = TRUE, data_split_method = 'NO_SPLIT') AS
SELECT prior_acute_1y, label
FROM claims_lab.readmit_model_input WHERE split = 'TRAIN';

SELECT roc_auc, precision, recall
FROM ML.EVALUATE(MODEL claims_lab.readmit_baseline,
  (SELECT * FROM claims_lab.readmit_model_input WHERE split = 'TEST'));


SELECT * FROM ML.GLOBAL_EXPLAIN(MODEL claims_lab.readmit_lr)
ORDER BY attribution DESC;

CREATE OR REPLACE MODEL claims_lab.readmit_baseline
OPTIONS (model_type = 'LOGISTIC_REG', input_label_cols = ['label'],
         auto_class_weights = TRUE, data_split_method = 'NO_SPLIT') AS
SELECT prior_acute_1y, label
FROM claims_lab.readmit_model_input WHERE split = 'TRAIN';

SELECT roc_auc, precision, recall
FROM ML.EVALUATE(MODEL claims_lab.readmit_baseline,
  (SELECT * FROM claims_lab.readmit_model_input WHERE split = 'TEST'));