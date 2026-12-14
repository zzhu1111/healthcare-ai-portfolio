select * 
from read_files(
'/Volumes/claims_lab/raw/landing/synthea/patients.csv',
  format => 'csv',
  header => true
)
limit 5;

select count(1) as patient_count
from read_files(
'/Volumes/claims_lab/raw/landing/synthea/patients.csv',
  format => 'csv',
  header => true
)
union
select count(1) as claim_count
from read_files(
'/Volumes/claims_lab/raw/landing/synthea/claims.csv',
  format => 'csv',
  header => true
)