
SELECT COUNT(*) AS row_count, COUNT(DISTINCT claim_id) AS claims,
       MIN(service_date) AS first_date, MAX(service_date) AS last_date
FROM claims_lab.fct_claims;


--A: not date filter
select count (*) from `zhen-ai-lab.claims_lab.fct_claims` where patient_id is not null;

--B: filter on the partition column
select count(*) from `zhen-ai-lab.claims_lab.fct_claims`
where service_date between '2020-01-01' and '2020-12-31';

select patient_id, EXTRACT(YEAR FROM service_date) AS service_year, count(*) as num_claims from zhen-ai-lab.claims_lab.fct_claims 
group by patient_id, extract(year from service_date)
order by num_claims desc;

--2 Running count of claims per patient over time
select patient_id, claim_id, service_date,
count(*) over (
  partition by patient_id
  order by service_date, claim_id
  ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW 
) as num_claims
from `zhen-ai-lab.claims_lab.fct_claims`
order by patient_id, service_date
limit 100;

-- 3 Rank providers by number of claims
select provider_id, 
count(*) as num_claims,
rank() over (order by count(*) desc) as provider_rank
from `zhen-ai-lab.claims_lab.fct_claims`
group by provider_id
order by provider_rank
limit 20;

-- 4cLatest claim per patient (like your drill!)	
select patient_id, claim_id, service_date,
row_number() over(
  partition by patient_id
  order by service_date DESC, claim_id DESC) as rn
from `zhen-ai-lab.claims_lab.fct_claims`
qualify rn = 1;


-- 5. Days since the patient's previous claim
SELECT
  patient_id,
  claim_id,
  service_date,
  lead(service_date) OVER (
    PARTITION BY patient_id
    ORDER BY service_date, claim_id
  ) AS next_date,
  DATE_DIFF(
    next_date,
    service_date,
    DAY
  ) AS days_since_previous
FROM claims_lab.fct_claims
ORDER BY patient_id, service_date
LIMIT 100;

-- 6 Flag: next claim within 30 days
SELECT
  patient_id,
  claim_id,
  service_date,
  LEAD(service_date) OVER w AS next_date,
  DATE_DIFF(LEAD(service_date) OVER w, service_date, DAY) AS days_to_next,
  COALESCE(DATE_DIFF(LEAD(service_date) OVER w, service_date, DAY) <= 30, FALSE) AS next_within_30d
FROM claims_lab.fct_claims
WINDOW w AS (PARTITION BY patient_id ORDER BY service_date, claim_id)
ORDER BY patient_id, service_date
LIMIT 100;

SELECT AVG(CAST(next_within_30d AS INT64)) AS share_within_30d
FROM ( SELECT
  patient_id,
  claim_id,
  service_date,
  LEAD(service_date) OVER w AS next_date,
  DATE_DIFF(LEAD(service_date) OVER w, service_date, DAY) AS days_to_next,
  COALESCE(DATE_DIFF(LEAD(service_date) OVER w, service_date, DAY) <= 30, FALSE) AS next_within_30d
FROM claims_lab.fct_claims
WINDOW w AS (PARTITION BY patient_id ORDER BY service_date, claim_id));


-- 7 Change in monthly claim volume	
WITH monthly AS (                                  -- step 1: one row per month
  SELECT
    DATE_TRUNC(service_date, MONTH) AS claim_month,
    COUNT(*) AS num_claims
  FROM claims_lab.fct_claims
  GROUP BY claim_month
)
SELECT                                             -- step 2: compare with the month before
  claim_month,
  num_claims,
  LAG(num_claims) OVER (ORDER BY claim_month) AS prev_month_claims,
  num_claims - LAG(num_claims) OVER (ORDER BY claim_month) AS change,
  ROUND(SAFE_DIVIDE(num_claims - LAG(num_claims) OVER (ORDER BY claim_month),
                    LAG(num_claims) OVER (ORDER BY claim_month)) * 100, 1) AS pct_change
FROM monthly
ORDER BY claim_month DESC
LIMIT 24;



-- 8. Top 3 diagnoses per year
WITH yearly AS (                                     -- step 1: count per year + diagnosis
  SELECT
    EXTRACT(YEAR FROM service_date) AS claim_year,
    primary_diagnosis,
    COUNT(*) AS num_claims
  FROM claims_lab.fct_claims
  GROUP BY claim_year, primary_diagnosis
)
SELECT                                               -- step 2: rank inside each year
  claim_year,
  primary_diagnosis,
  num_claims,
  ROW_NUMBER() OVER (PARTITION BY claim_year ORDER BY num_claims DESC) AS rn
FROM yearly
QUALIFY rn <= 3
ORDER BY claim_year DESC, rn;

-- 9. Each patient's share of all patient-owed money
WITH patient_owed AS (                               -- step 1: one row per patient
  SELECT
    patient_id,
    SUM(outstanding_patient) AS owed
  FROM claims_lab.fct_claims
  GROUP BY patient_id
)
SELECT                                               -- step 2: share of the total
  patient_id,
  owed,
  SUM(owed) OVER () AS total_owed,
  ROUND(SAFE_DIVIDE(owed, SUM(owed) OVER ()) * 100, 2) AS pct_of_total
FROM patient_owed
ORDER BY owed DESC
LIMIT 20;

SELECT
  COUNT(*)                              AS claims,
  COUNTIF(outstanding_patient > 0)      AS patient_owes_something,
  COUNTIF(outstanding_primary > 0)      AS primary_owes_something,
  SUM(outstanding_patient)              AS total_patient,
  SUM(outstanding_primary)              AS total_primary
FROM claims_lab.fct_claims;


-- 10 7-day moving average of claims per day	

WITH daily AS (                                   -- step 1: claims per day
  SELECT
    service_date AS claim_day,
    COUNT(*) AS num_claims
  FROM claims_lab.fct_claims
  WHERE service_date >= '2020-01-01'              -- recent data only
  GROUP BY claim_day
)
SELECT                                            -- step 2: average of the last 7 rows
  claim_day,
  num_claims,
  ROUND(AVG(num_claims) OVER (
    ORDER BY claim_day
    ROWS BETWEEN 6 PRECEDING AND CURRENT ROW      -- this row + the 6 before = 7 rows
  ), 1) AS avg_7d
FROM daily
ORDER BY claim_day;

SELECT MIN(service_date) AS first_date, MAX(service_date) AS last_date
FROM claims_lab.fct_claims;
