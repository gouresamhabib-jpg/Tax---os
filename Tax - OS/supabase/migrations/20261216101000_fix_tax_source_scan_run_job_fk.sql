alter table taxos_prototype.tax_source_scan_runs
  drop constraint if exists tax_source_scan_runs_job_fk;
alter table taxos_prototype.tax_source_scan_runs
  add constraint tax_source_scan_runs_job_fk
  foreign key (firm_id, job_id)
  references taxos_prototype.tax_agent_jobs(firm_id, id)
  on delete set null (job_id);