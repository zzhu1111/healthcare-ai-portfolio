
CREATE OR REPLACE TABLE claims_lab.fct_claims
PARTITION BY DATE_TRUNC(service_date, MONTH)   -- one partition per month
CLUSTER BY patient_id, provider_id             -- sort data inside each partition
AS
SELECT
  Id                                  AS claim_id,
  PATIENTID                           AS patient_id,
  PROVIDERID                          AS provider_id,
  PRIMARYPATIENTINSURANCEID           AS primary_payer_id,
  DIAGNOSIS1                          AS primary_diagnosis,
  DATE(SERVICEDATE)                   AS service_date,
  SERVICEDATE                         AS service_ts,
  SAFE_CAST(OUTSTANDING1 AS NUMERIC)  AS outstanding_primary,
  SAFE_CAST(OUTSTANDING2 AS NUMERIC)  AS outstanding_secondary,
  SAFE_CAST(OUTSTANDINGP AS NUMERIC)  AS outstanding_patient
FROM claims_lab.claims;

