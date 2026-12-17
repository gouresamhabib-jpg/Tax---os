-- Complete the legal-agent queue runtime contract.
-- Record each job creation and state transition in the append-only audit table.

create or replace function private.record_tax_agent_job_event()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if tg_op = 'INSERT' then
    insert into taxos_prototype.tax_agent_job_events
      (firm_id, job_id, event_type, from_status, to_status, message, event_metadata)
    values
      (new.firm_id, new.id, 'job_created', null, new.status,
       'Tax agent job created.',
       jsonb_build_object('job_type', new.job_type, 'source_id', new.source_id));
    return new;
  end if;

  if old.status is distinct from new.status then
    insert into taxos_prototype.tax_agent_job_events
      (firm_id, job_id, event_type, from_status, to_status, message, event_metadata)
    values
      (new.firm_id, new.id, 'status_changed', old.status, new.status,
       'Tax agent job status changed.',
       jsonb_build_object(
         'job_type', new.job_type,
         'attempts', new.attempts,
         'worker_id', new.locked_by,
         'last_error_code', new.last_error_code
       ));
  end if;
  return new;
end;
$$;

drop trigger if exists tax_agent_jobs_audit_events on taxos_prototype.tax_agent_jobs;
create trigger tax_agent_jobs_audit_events
after insert or update of status on taxos_prototype.tax_agent_jobs
for each row execute function private.record_tax_agent_job_event();

-- Expose stale-job recovery only through a service-role-gated PostgREST RPC.
create or replace function taxos_prototype.recover_stale_tax_agent_jobs()
returns integer
language sql
security definer
set search_path = ''
as $$
  select private.recover_stale_tax_agent_jobs();
$$;

revoke all on function taxos_prototype.recover_stale_tax_agent_jobs() from public, anon, authenticated;
grant usage on schema taxos_prototype to service_role;
grant execute on function taxos_prototype.recover_stale_tax_agent_jobs() to service_role;

-- Audit events are written only by the SECURITY DEFINER trigger.
revoke update, delete, truncate on taxos_prototype.tax_agent_job_events from service_role;
