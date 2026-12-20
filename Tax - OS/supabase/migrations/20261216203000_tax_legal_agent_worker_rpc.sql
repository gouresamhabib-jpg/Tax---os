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