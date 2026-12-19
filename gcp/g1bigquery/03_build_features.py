import pandas as pd
from google.cloud import bigquery

client = bigquery.Client(project="zhen-ai-lab")   # uses your gcloud login, no key

# 1. Build the feature table in BigQuery (the heavy work stays in the warehouse)
features_sql = """
CREATE OR REPLACE TABLE claims_lab.readmit_features AS
SELECT
  i.encounter_id,
  i.patient_id,
  i.encounter_class,
  i.admit_ts,
  DATE_DIFF(DATE(i.admit_ts), p.BIRTHDATE, YEAR)      AS age,
  p.GENDER                                            AS gender,
  TIMESTAMP_DIFF(i.discharge_ts, i.admit_ts, HOUR)    AS los_hours,
  i.stay_cost,
  COUNTIF(e.ENCOUNTERCLASS IN ('inpatient', 'emergency')) AS prior_acute_1y,
  COUNT(e.Id)                                         AS prior_visits_1y,
  i.return_30d
FROM claims_lab.inpatient_stays i
JOIN claims_lab.patients p
  ON p.Id = i.patient_id
LEFT JOIN claims_lab.encounters e                     -- only visits BEFORE this one, in the past year
  ON  e.PATIENT = i.patient_id
  AND e.START <  i.admit_ts
  AND e.START >= TIMESTAMP_SUB(i.admit_ts, INTERVAL 365 DAY)
GROUP BY i.encounter_id, i.patient_id, i.encounter_class, i.admit_ts,
         age, gender, los_hours, i.stay_cost, i.return_30d
"""
client.query(features_sql).result()                  # .result() waits until it's done
print("Feature table created.")

# 2. Pull it into pandas and look at it
df = client.query("SELECT * FROM claims_lab.readmit_features").to_dataframe()

print("Rows:", len(df), "| return rate:", round(df["return_30d"].mean() * 100, 1), "%")
print(df.describe().round(1))

# 3. Which features seem to matter? Return rate by group
print(df.groupby("encounter_class")["return_30d"].mean().round(3))
print(df.groupby(pd.cut(df["prior_acute_1y"], [-1, 0, 1, 3, 100]))["return_30d"].mean().round(3))
print(df.groupby(pd.cut(df["age"], [0, 18, 40, 65, 120]))["return_30d"].mean().round(3))