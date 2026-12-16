-- Extend the existing TaxOS legal-agent queue and source registry.
-- The base queue and scan-run tables already exist; this migration deliberately reuses them.

alter table taxos_prototype.tax_agent_jobs
  add column if not exists lease_expires_at timestamptz;

alter table taxos_prototype.tax_import_sources
  add column if not exists adapter_type text not null default 'html'
    check (adapter_type in ('html','pdf_repository','sitemap','rss','manual','search_api')),
  add column if not exists adapter_config jsonb not null default '{}'::jsonb
    check (jsonb_typeof(adapter_config) = 'object'),
  add column if not exists review_required boolean not null default true,
  add column if not exists max_pages_per_scan integer not null default 100
    check (max_pages_per_scan between 1 and 2000),
  add column if not exists consecutive_failures integer not null default 0
    check (consecutive_failures >= 0),
  add column if not exists last_scan_error text,
  add column if not exists disabled_until timestamptz;

create index if not exists tax_import_sources_due_scan_idx
  on taxos_prototype.tax_import_sources(next_scan_at)
  where is_active = true and monitoring_enabled = true and discovery_enabled = true;

create index if not exists tax_agent_jobs_lease_expiry_idx
  on taxos_prototype.tax_agent_jobs(lease_expires_at)
  where status = 'running';

-- Preserve the existing queue contract and priority ordering; add an explicit worker lease.
create or replace function private.claim_tax_agent_jobs(
  p_worker_id text,
  p_limit integer default 5
)
returns setof taxos_prototype.tax_agent_jobs
language plpgsql
volatile
security definer
set search_path = ''
as $function$
begin
  if coalesce(auth.jwt() ->> 'role', '') <> 'service_role' then
    raise insufficient_privilege using message = 'Only the TaxOS service worker may claim agent jobs.';
  end if;

  if p_worker_id is null or length(trim(p_worker_id)) = 0 then
    raise invalid_parameter_value using message = 'A worker identifier is required.';
  end if;

  return query
  with picked as (
    select j.id
    from taxos_prototype.tax_agent_jobs as j
    where j.status in ('queued','retry_wait')
      and j.available_at <= now()
      and j.attempts < j.max_attempts
    order by j.priority asc, j.available_at asc, j.created_at asc
    for update skip locked
    limit greatest(1, least(coalesce(p_limit, 5), 20))
  )
  update taxos_prototype.tax_agent_jobs as j
  set status = 'running',
      attempts = j.attempts + 1,
      locked_at = now(),
      locked_by = p_worker_id,
      heartbeat_at = now(),
      lease_expires_at = now() + interval '10 minutes',
      started_at = coalesce(j.started_at, now()),
      updated_at = now()
  from picked
  where j.id = picked.id
  returning j.*;
end;
$function$;

revoke all on function private.claim_tax_agent_jobs(text, integer) from public, anon, authenticated;
grant execute on function private.claim_tax_agent_jobs(text, integer) to service_role;

-- Worker heartbeat extends only the lease owned by that worker.
create or replace function private.heartbeat_tax_agent_job(
  p_job_id uuid,
  p_worker_id text,
  p_extend_seconds integer default 600
)
returns boolean
language plpgsql
volatile
security definer
set search_path = ''
as $function$
declare
  v_updated boolean := false;
begin
  if coalesce(auth.jwt() ->> 'role', '') <> 'service_role' then
    raise insufficient_privilege using message = 'Only the TaxOS service worker may heartbeat agent jobs.';
  end if;

  update taxos_prototype.tax_agent_jobs
  set heartbeat_at = now(),
      lease_expires_at = now() + make_interval(secs => greatest(60, least(coalesce(p_extend_seconds, 600), 3600))),
      updated_at = now()
  where id = p_job_id
    and status = 'running'
    and locked_by = p_worker_id
  returning true into v_updated;

  return coalesce(v_updated, false);
end;
$function$;

revoke all on function private.heartbeat_tax_agent_job(uuid, text, integer) from public, anon, authenticated;
grant execute on function private.heartbeat_tax_agent_job(uuid, text, integer) to service_role;

-- Recover abandoned jobs with exponential backoff and a dead-letter terminal state.
create or replace function private.recover_stale_tax_agent_jobs()
returns integer
language plpgsql
volatile
security definer
set search_path = ''
as $function$
declare
  v_count integer;
begin
  if coalesce(auth.jwt() ->> 'role', '') <> 'service_role' then
    raise insufficient_privilege using message = 'Only the TaxOS service worker may recover agent jobs.';
  end if;

  update taxos_prototype.tax_agent_jobs
  set status = case when attempts >= max_attempts then 'dead_letter' else 'retry_wait' end,
      available_at = case
        when attempts >= max_attempts then available_at
        else now() + make_interval(secs => least(3600, 30 * power(2, greatest(0, attempts - 1))::integer))
      end,
      last_error_code = 'worker_lease_expired',
      last_error = 'Worker lease expired before the job was completed.',
      locked_at = null,
      locked_by = null,
      heartbeat_at = null,
      lease_expires_at = null,
      completed_at = case when attempts >= max_attempts then now() else null end,
      updated_at = now()
  where status = 'running'
    and lease_expires_at is not null
    and lease_expires_at < now();

  get diagnostics v_count = row_count;
  return v_count;
end;
$function$;

revoke all on function private.recover_stale_tax_agent_jobs() from public, anon, authenticated;
grant execute on function private.recover_stale_tax_agent_jobs() to service_role;

comment on column taxos_prototype.tax_agent_jobs.lease_expires_at is
  'Worker lease expiry; stale running jobs can be safely recovered after this timestamp.';
comment on column taxos_prototype.tax_import_sources.adapter_type is
  'Source connector type used by the autonomous source-monitoring agent.';
comment on column taxos_prototype.tax_import_sources.adapter_config is
  'Validated connector-specific configuration; must not contain secrets.';
comment on function private.claim_tax_agent_jobs(text, integer) is
  'Atomically claims due TaxOS agent jobs and establishes a 10-minute worker lease.';
