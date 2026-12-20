-- Restricted PostgREST entry points for the service-only queue worker.
create or replace function taxos_prototype.claim_tax_agent_jobs(p_worker_id text, p_limit integer default 5)
returns setof taxos_prototype.tax_agent_jobs
language sql
security definer
set search_path = ''
as $$
  select * from private.claim_tax_agent_jobs(p_worker_id, p_limit);
$$;

create or replace function taxos_prototype.enqueue_due_tax_source_scans(p_limit integer default 50)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare v_count integer := 0;
begin
  if coalesce(auth.jwt() ->> 'role', '') <> 'service_role' then
    raise insufficient_privilege using message = 'Only the TaxOS service worker may enqueue agent jobs.';
  end if;
  with due_sources as (
    select s.id, s.firm_id
    from taxos_prototype.tax_import_sources s
    where s.is_active and s.discovery_enabled and s.monitoring_enabled
      and s.adapter_type in ('html','pdf_repository')
      and (s.disabled_until is null or s.disabled_until <= now())
      and s.next_scan_at <= now()
    order by s.next_scan_at asc
    limit greatest(1, least(coalesce(p_limit, 50), 200))
  ), inserted as (
    insert into taxos_prototype.tax_agent_jobs
      (firm_id, source_id, job_type, status, priority, payload, dedupe_key, max_attempts)
    select d.firm_id, d.id, 'source_scan', 'queued', 100, '{}'::jsonb,
      'source_scan:' || d.id::text || ':' || to_char(date_trunc('hour', now()), 'YYYYMMDDHH24'), 5
    from due_sources d
    on conflict (firm_id, job_type, dedupe_key)
      where dedupe_key is not null and status in ('queued','running','retry_wait')
    do nothing
    returning 1
  )
  select count(*) into v_count from inserted;
  return v_count;
end;
$$;

revoke all on function taxos_prototype.claim_tax_agent_jobs(text, integer) from public, anon, authenticated;
revoke all on function taxos_prototype.enqueue_due_tax_source_scans(integer) from public, anon, authenticated;
grant usage on schema taxos_prototype to service_role;
grant execute on function taxos_prototype.claim_tax_agent_jobs(text, integer) to service_role;
grant execute on function taxos_prototype.enqueue_due_tax_source_scans(integer) to service_role;

-- Serialize document imports so concurrent requests cannot create duplicate
-- legal-library documents from the same pending candidate.
alter table taxos_prototype.tax_import_candidates
  add column if not exists processing_started_at timestamptz,
  add column if not exists processing_token uuid;

alter table taxos_prototype.tax_import_candidates
  drop constraint if exists tax_import_candidates_status_check;

alter table taxos_prototype.tax_import_candidates
  add constraint tax_import_candidates_status_check
  check (status in ('pending','approved','rejected','importing','imported'));

create index if not exists tax_import_candidates_import_lease_idx
  on taxos_prototype.tax_import_candidates (processing_started_at)
  where status = 'importing';

 
-- Record job creation and status transitions in the append-only audit table.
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
revoke all on function private.record_tax_agent_job_event() from public, anon, authenticated, service_role;

create trigger tax_agent_jobs_audit_events
after insert or update of status on taxos_prototype.tax_agent_jobs
for each row execute function private.record_tax_agent_job_event();

-- The worker updates claimed jobs directly through PostgREST.
-- It does not need direct INSERT, DELETE, or TRUNCATE access to the queue.
revoke all on table taxos_prototype.tax_agent_jobs from service_role;
grant select, update on table taxos_prototype.tax_agent_jobs to service_role;

-- Preserve the audit trail: deleting a job must not cascade-delete its events.
alter table taxos_prototype.tax_agent_job_events
  drop constraint if exists tax_agent_job_events_firm_id_job_id_fkey;
alter table taxos_prototype.tax_agent_job_events
  add constraint tax_agent_job_events_firm_id_job_id_fkey
  foreign key (firm_id, job_id)
  references taxos_prototype.tax_agent_jobs(firm_id, id)
  on delete restrict;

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
revoke insert, update, delete, truncate on taxos_prototype.tax_agent_job_events from service_role;
