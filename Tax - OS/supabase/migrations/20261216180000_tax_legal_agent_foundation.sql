-- TaxOS Legal Agent foundation: durable jobs and source monitoring history.
-- All writes are performed by trusted backend workers; firm members can read their own activity.

create table if not exists taxos_prototype.tax_agent_jobs (
  id uuid primary key default gen_random_uuid(),
  firm_id uuid not null references taxos_prototype.firms(id) on delete cascade,
  job_type text not null check (job_type in (
    'source_scan',
    'candidate_ingest',
    'document_extract',
    'document_ocr',
    'legal_analyze',
    'relationship_suggest',
    'embedding_generate'
  )),
  status text not null default 'queued' check (status in (
    'queued','running','retry','succeeded','failed','cancelled','review_required'
  )),
  priority smallint not null default 100 check (priority between 0 and 1000),
  payload jsonb not null default '{}'::jsonb check (jsonb_typeof(payload) = 'object'),
  result jsonb not null default '{}'::jsonb check (jsonb_typeof(result) = 'object'),
  idempotency_key text,
  attempts integer not null default 0 check (attempts >= 0),
  max_attempts integer not null default 5 check (max_attempts between 1 and 20),
  scheduled_at timestamptz not null default now(),
  locked_at timestamptz,
  lock_expires_at timestamptz,
  locked_by text,
  last_error_code text,
  last_error text,
  created_by_membership_id uuid,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  started_at timestamptz,
  completed_at timestamptz,
  unique (firm_id, id),
  foreign key (firm_id, created_by_membership_id)
    references taxos_prototype.firm_memberships(firm_id, id)
);

create unique index if not exists tax_agent_jobs_idempotency_uidx
  on taxos_prototype.tax_agent_jobs(firm_id, idempotency_key)
  where idempotency_key is not null;

create index if not exists tax_agent_jobs_claim_idx
  on taxos_prototype.tax_agent_jobs(status, scheduled_at, priority desc, created_at)
  where status in ('queued','retry');

create index if not exists tax_agent_jobs_firm_history_idx
  on taxos_prototype.tax_agent_jobs(firm_id, created_at desc);

create table if not exists taxos_prototype.tax_source_scan_runs (
  id uuid primary key default gen_random_uuid(),
  firm_id uuid not null references taxos_prototype.firms(id) on delete cascade,
  source_id uuid not null,
  agent_job_id uuid,
  status text not null default 'running'
    check (status in ('running','succeeded','partial','failed','cancelled')),
  started_at timestamptz not null default now(),
  completed_at timestamptz,
  pages_checked integer not null default 0 check (pages_checked >= 0),
  candidates_found integer not null default 0 check (candidates_found >= 0),
  candidates_new integer not null default 0 check (candidates_new >= 0),
  candidates_duplicate integer not null default 0 check (candidates_duplicate >= 0),
  result_metadata jsonb not null default '{}'::jsonb
    check (jsonb_typeof(result_metadata) = 'object'),
  error_code text,
  error_message text,
  created_at timestamptz not null default now(),
  foreign key (firm_id, source_id)
    references taxos_prototype.tax_import_sources(firm_id, id) on delete cascade,
  foreign key (firm_id, agent_job_id)
    references taxos_prototype.tax_agent_jobs(firm_id, id) on delete set null
);

create index if not exists tax_source_scan_runs_source_history_idx
  on taxos_prototype.tax_source_scan_runs(firm_id, source_id, started_at desc);

create index if not exists tax_source_scan_runs_status_idx
  on taxos_prototype.tax_source_scan_runs(status, started_at desc);

-- Extend existing source registry with adapter-specific monitoring controls.
alter table taxos_prototype.tax_import_sources
  add column if not exists adapter_type text not null default 'html'
    check (adapter_type in ('html','pdf_repository','sitemap','rss','manual','search_api')),
  add column if not exists review_required boolean not null default true,
  add column if not exists max_pages_per_scan integer not null default 100
    check (max_pages_per_scan between 1 and 2000),
  add column if not exists consecutive_failures integer not null default 0
    check (consecutive_failures >= 0),
  add column if not exists last_scan_error text,
  add column if not exists disabled_until timestamptz;

create index if not exists tax_import_sources_due_scan_idx
  on taxos_prototype.tax_import_sources(next_scan_at)
  where is_active = true and monitoring_enabled = true;

alter table taxos_prototype.tax_agent_jobs enable row level security;
alter table taxos_prototype.tax_source_scan_runs enable row level security;

drop policy if exists tax_agent_jobs_select_member on taxos_prototype.tax_agent_jobs;
create policy tax_agent_jobs_select_member
  on taxos_prototype.tax_agent_jobs
  for select to authenticated
  using (private.is_active_firm_member(firm_id));

drop policy if exists tax_source_scan_runs_select_member on taxos_prototype.tax_source_scan_runs;
create policy tax_source_scan_runs_select_member
  on taxos_prototype.tax_source_scan_runs
  for select to authenticated
  using (private.is_active_firm_member(firm_id));

grant usage on schema taxos_prototype to authenticated, service_role;
grant select on taxos_prototype.tax_agent_jobs to authenticated;
grant select on taxos_prototype.tax_source_scan_runs to authenticated;
grant all on taxos_prototype.tax_agent_jobs to service_role;
grant all on taxos_prototype.tax_source_scan_runs to service_role;
grant all on taxos_prototype.tax_import_sources to service_role;

-- Atomically claim due work. SKIP LOCKED allows multiple workers without double-claiming.
create or replace function private.claim_tax_agent_jobs(
  p_worker_id text,
  p_limit integer default 10
)
returns setof taxos_prototype.tax_agent_jobs
language sql
volatile
security invoker
set search_path = ''
as $function$
  with picked as (
    select j.id
    from taxos_prototype.tax_agent_jobs as j
    where j.status in ('queued','retry')
      and j.scheduled_at <= now()
      and (j.lock_expires_at is null or j.lock_expires_at < now())
    order by j.priority desc, j.scheduled_at, j.created_at
    for update skip locked
    limit greatest(1, least(coalesce(p_limit, 10), 50))
  )
  update taxos_prototype.tax_agent_jobs as j
  set status = 'running',
      attempts = j.attempts + 1,
      locked_at = now(),
      lock_expires_at = now() + interval '10 minutes',
      locked_by = left(coalesce(nullif(p_worker_id, ''), 'worker'), 120),
      started_at = coalesce(j.started_at, now()),
      updated_at = now()
  from picked
  where j.id = picked.id
  returning j.*;
$function$;

revoke all on function private.claim_tax_agent_jobs(text, integer) from public, anon, authenticated;
grant execute on function private.claim_tax_agent_jobs(text, integer) to service_role;

-- Recover jobs abandoned by a crashed worker; terminally fail jobs that exhausted retries.
create or replace function private.recover_stale_tax_agent_jobs()
returns integer
language plpgsql
volatile
security invoker
set search_path = ''
as $function$
declare
  v_count integer;
begin
  update taxos_prototype.tax_agent_jobs
  set status = case when attempts >= max_attempts then 'failed' else 'retry' end,
      scheduled_at = case
        when attempts >= max_attempts then scheduled_at
        else now() + make_interval(secs => least(3600, 30 * power(2, greatest(0, attempts - 1))::integer))
      end,
      last_error_code = 'worker_lease_expired',
      last_error = 'Worker lease expired before the job was completed.',
      locked_at = null,
      lock_expires_at = null,
      locked_by = null,
      completed_at = case when attempts >= max_attempts then now() else null end,
      updated_at = now()
  where status = 'running'
    and lock_expires_at is not null
    and lock_expires_at < now();

  get diagnostics v_count = row_count;
  return v_count;
end;
$function$;

revoke all on function private.recover_stale_tax_agent_jobs() from public, anon, authenticated;
grant execute on function private.recover_stale_tax_agent_jobs() to service_role;

comment on table taxos_prototype.tax_agent_jobs is
  'Durable, tenant-scoped queue for TaxOS legal research agents. Backend workers own writes.';
comment on table taxos_prototype.tax_source_scan_runs is
  'Audit history for autonomous scans of registered legal information sources.';
comment on function private.claim_tax_agent_jobs(text, integer) is
  'Atomically claims due TaxOS agent jobs for a trusted backend worker using SKIP LOCKED.';
