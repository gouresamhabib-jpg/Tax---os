-- TaxOS Legal Agent Foundation (Phase 1)
-- Adds source governance metadata, durable background jobs, scan history and worker-safe claiming.
-- Existing import tables and document workflows remain backward compatible.

begin;

alter table taxos_prototype.tax_import_sources
  add column if not exists source_category text not null default 'official'
    check (source_category in ('official','judicial','professional','academic','internal')),
  add column if not exists trust_level text not null default 'unverified'
    check (trust_level in ('primary','official_secondary','professional','academic','unverified')),
  add column if not exists allowed_hosts text[] not null default '{}',
  add column if not exists discovery_enabled boolean not null default true,
  add column if not exists monitoring_enabled boolean not null default true,
  add column if not exists scan_interval_minutes integer not null default 360
    check (scan_interval_minutes between 15 and 43200),
  add column if not exists last_etag text,
  add column if not exists last_modified_header text,
  add column if not exists last_content_sha256 text,
  add column if not exists last_successful_scan_at timestamptz,
  add column if not exists next_scan_at timestamptz not null default now(),
  add column if not exists source_metadata jsonb not null default '{}'::jsonb
    check (jsonb_typeof(source_metadata) = 'object'),
  add column if not exists updated_at timestamptz not null default now();

update taxos_prototype.tax_import_sources
set allowed_hosts = array[
      lower(regexp_replace(split_part(regexp_replace(base_url, '^https?://', ''), '/', 1), ':.*$', ''))
    ]
where cardinality(allowed_hosts) = 0
  and base_url ~* '^https?://';

-- Existing government sources are marked as primary/official; all newly added sources
-- still require an explicit trust classification and human review before publication.
update taxos_prototype.tax_import_sources
set trust_level = 'primary',
    source_category = 'official'
where lower(base_url) ~* '^https?://([^/]+\.)?gov\.eg([/:]|$)';

alter table taxos_prototype.tax_import_candidates
  add column if not exists canonical_url text,
  add column if not exists content_sha256 text,
  add column if not exists source_published_at timestamptz,
  add column if not exists discovery_metadata jsonb not null default '{}'::jsonb
    check (jsonb_typeof(discovery_metadata) = 'object'),
  add column if not exists last_processing_error text;

create index if not exists tax_import_sources_monitoring_due_idx
  on taxos_prototype.tax_import_sources (next_scan_at)
  where is_active and monitoring_enabled;

create index if not exists tax_import_candidates_content_hash_idx
  on taxos_prototype.tax_import_candidates (firm_id, content_sha256)
  where content_sha256 is not null;

create table if not exists taxos_prototype.tax_source_scan_runs (
  id uuid primary key default gen_random_uuid(),
  firm_id uuid not null references taxos_prototype.firms(id) on delete cascade,
  source_id uuid not null,
  job_id uuid,
  started_at timestamptz not null default now(),
  completed_at timestamptz,
  status text not null default 'running'
    check (status in ('running','succeeded','partial','failed','cancelled')),
  pages_checked integer not null default 0 check (pages_checked >= 0),
  candidates_found integer not null default 0 check (candidates_found >= 0),
  candidates_new integer not null default 0 check (candidates_new >= 0),
  candidates_duplicate integer not null default 0 check (candidates_duplicate >= 0),
  error_code text,
  error_message text,
  scan_metadata jsonb not null default '{}'::jsonb
    check (jsonb_typeof(scan_metadata) = 'object'),
  created_at timestamptz not null default now(),
  unique (firm_id, id),
  foreign key (firm_id, source_id)
    references taxos_prototype.tax_import_sources(firm_id, id) on delete cascade
);

create table if not exists taxos_prototype.tax_agent_jobs (
  id uuid primary key default gen_random_uuid(),
  firm_id uuid not null references taxos_prototype.firms(id) on delete cascade,
  source_id uuid,
  document_id uuid,
  job_type text not null check (job_type in (
    'source_discovery','source_scan','document_ingest','document_extract',
    'document_ocr','legal_analyze','legal_relationships','document_embed'
  )),
  status text not null default 'queued'
    check (status in ('queued','running','retry_wait','succeeded','dead_letter','cancelled')),
  priority smallint not null default 100 check (priority between 0 and 1000),
  payload jsonb not null default '{}'::jsonb check (jsonb_typeof(payload) = 'object'),
  result jsonb not null default '{}'::jsonb check (jsonb_typeof(result) = 'object'),
  dedupe_key text,
  attempts integer not null default 0 check (attempts >= 0),
  max_attempts integer not null default 5 check (max_attempts between 1 and 20),
  available_at timestamptz not null default now(),
  locked_at timestamptz,
  locked_by text,
  heartbeat_at timestamptz,
  started_at timestamptz,
  completed_at timestamptz,
  last_error_code text,
  last_error text,
  created_by_membership_id uuid,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (firm_id, id),
  foreign key (firm_id, source_id)
    references taxos_prototype.tax_import_sources(firm_id, id) on delete cascade,
  foreign key (firm_id, document_id)
    references taxos_prototype.tax_knowledge_documents(firm_id, id) on delete cascade,
  foreign key (firm_id, created_by_membership_id)
    references taxos_prototype.firm_memberships(firm_id, id)
);

create table if not exists taxos_prototype.tax_agent_job_events (
  id uuid primary key default gen_random_uuid(),
  firm_id uuid not null,
  job_id uuid not null,
  event_type text not null,
  from_status text,
  to_status text,
  message text,
  event_metadata jsonb not null default '{}'::jsonb
    check (jsonb_typeof(event_metadata) = 'object'),
  created_at timestamptz not null default now(),
  foreign key (firm_id, job_id)
    references taxos_prototype.tax_agent_jobs(firm_id, id) on delete cascade
);

alter table taxos_prototype.tax_source_scan_runs
  add constraint tax_source_scan_runs_job_fk
  foreign key (firm_id, job_id)
  references taxos_prototype.tax_agent_jobs(firm_id, id) on delete set null;

create index if not exists tax_agent_jobs_claim_idx
  on taxos_prototype.tax_agent_jobs (priority asc, available_at asc, created_at asc)
  where status in ('queued','retry_wait');

create index if not exists tax_agent_jobs_firm_status_idx
  on taxos_prototype.tax_agent_jobs (firm_id, status, created_at desc);

create unique index if not exists tax_agent_jobs_active_dedupe_idx
  on taxos_prototype.tax_agent_jobs (firm_id, job_type, dedupe_key)
  where dedupe_key is not null
    and status in ('queued','running','retry_wait');

create index if not exists tax_agent_job_events_job_idx
  on taxos_prototype.tax_agent_job_events (firm_id, job_id, created_at desc);

create index if not exists tax_source_scan_runs_source_idx
  on taxos_prototype.tax_source_scan_runs (firm_id, source_id, started_at desc);

alter table taxos_prototype.tax_source_scan_runs enable row level security;
alter table taxos_prototype.tax_agent_jobs enable row level security;
alter table taxos_prototype.tax_agent_job_events enable row level security;

drop policy if exists tax_source_scan_runs_select_manager on taxos_prototype.tax_source_scan_runs;
create policy tax_source_scan_runs_select_manager
  on taxos_prototype.tax_source_scan_runs for select
  using (private.is_firm_manager(firm_id));

drop policy if exists tax_agent_jobs_select_manager on taxos_prototype.tax_agent_jobs;
create policy tax_agent_jobs_select_manager
  on taxos_prototype.tax_agent_jobs for select
  using (private.is_firm_manager(firm_id));

drop policy if exists tax_agent_job_events_select_manager on taxos_prototype.tax_agent_job_events;
create policy tax_agent_job_events_select_manager
  on taxos_prototype.tax_agent_job_events for select
  using (private.is_firm_manager(firm_id));

grant select on taxos_prototype.tax_source_scan_runs to authenticated;
grant select on taxos_prototype.tax_agent_jobs to authenticated;
grant select on taxos_prototype.tax_agent_job_events to authenticated;
grant all on taxos_prototype.tax_source_scan_runs to service_role;
grant all on taxos_prototype.tax_agent_jobs to service_role;
grant all on taxos_prototype.tax_agent_job_events to service_role;

-- Workers claim jobs atomically. SKIP LOCKED allows multiple workers without duplicate claims.
create or replace function private.claim_tax_agent_jobs(
  p_worker_id text,
  p_limit integer default 5
)
returns setof taxos_prototype.tax_agent_jobs
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if coalesce(auth.role(), '') <> 'service_role' then
    raise insufficient_privilege using message = 'Only the TaxOS service worker may claim agent jobs.';
  end if;

  if p_worker_id is null or length(trim(p_worker_id)) = 0 then
    raise invalid_parameter_value using message = 'A worker identifier is required.';
  end if;

  return query
  with picked as (
    select j.id
    from taxos_prototype.tax_agent_jobs j
    where j.status in ('queued','retry_wait')
      and j.available_at <= now()
      and j.attempts < j.max_attempts
    order by j.priority asc, j.available_at asc, j.created_at asc
    for update skip locked
    limit greatest(1, least(coalesce(p_limit, 5), 20))
  )
  update taxos_prototype.tax_agent_jobs j
  set status = 'running',
      attempts = j.attempts + 1,
      locked_at = now(),
      locked_by = p_worker_id,
      heartbeat_at = now(),
      started_at = coalesce(j.started_at, now()),
      updated_at = now()
  from picked
  where j.id = picked.id
  returning j.*;
end;
$function$;

revoke all on function private.claim_tax_agent_jobs(text, integer) from public, anon, authenticated;
grant execute on function private.claim_tax_agent_jobs(text, integer) to service_role;

comment on table taxos_prototype.tax_agent_jobs is
  'Durable, firm-scoped background queue for TaxOS legal source and document agents. Workers only; results require human approval before publication.';
comment on table taxos_prototype.tax_agent_job_events is
  'Append-only audit trail for TaxOS legal agent job state transitions.';
comment on table taxos_prototype.tax_source_scan_runs is
  'Per-source monitoring and discovery execution history.';
comment on function private.claim_tax_agent_jobs(text, integer) is
  'Atomically claims queued TaxOS agent jobs using FOR UPDATE SKIP LOCKED; service_role only.';

commit;