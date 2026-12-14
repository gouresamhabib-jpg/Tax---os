-- Add structured classification fields to the Egyptian tax appeal precedent library.
alter table taxos_prototype.tax_appeal_cases
  add column if not exists tax_year integer,
  add column if not exists dispute_subject text,
  add column if not exists decision_authority text;

alter table taxos_prototype.tax_appeal_cases
  add constraint tax_appeal_cases_tax_year_check
  check (tax_year is null or tax_year between 1900 and 2200);

create index if not exists tax_appeal_cases_firm_tax_year_idx
  on taxos_prototype.tax_appeal_cases (firm_id, tax_type, tax_year desc);

create index if not exists tax_appeal_cases_firm_subject_idx
  on taxos_prototype.tax_appeal_cases (firm_id, dispute_subject);

