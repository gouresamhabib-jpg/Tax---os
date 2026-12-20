-- Extension activation is managed at the Supabase project level. Enable pg_cron
-- and pg_net in Dashboard -> Database -> Extensions before applying this migration.
-- Do not create/relocate platform-managed extensions from an application migration.
do $extension_grants$
begin
  if to_regclass('cron.job') is not null then
    execute 'grant usage on schema cron to postgres';
    execute 'grant all privileges on all tables in schema cron to postgres';
  end if;
end;
$extension_grants$;

-- Schedule the worker only when Cron, pg_net, Vault, and both Vault secrets are ready.
create or replace function private.invoke_tax_legal_agent_worker()
returns bigint
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_key text;
  v_url text;
  v_request_id bigint;
begin
  select decrypted_secret into v_key
  from vault.decrypted_secrets
  where name = 'taxos_supabase_secret_key'
  limit 1;

  select decrypted_secret into v_url
  from vault.decrypted_secrets
  where name = 'taxos_supabase_url'
  limit 1;

  if v_key is null or length(v_key) = 0
     or v_url is null or v_url !~ '^https://[a-z0-9-]+\.supabase\.co/?$' then
    return null;
  end if;

  select net.http_post(
    url := rtrim(v_url, '/') || '/functions/v1/tax-legal-agent-worker',
    body := '{}'::jsonb,
    headers := jsonb_build_object(
      'Content-Type', 'application/json',
      'apikey', v_key
    ),
    timeout_milliseconds := 15000
  ) into v_request_id;
  return v_request_id;
end;
$$;

revoke all on function private.invoke_tax_legal_agent_worker() from public, anon, authenticated, service_role;

do $schedule$
begin
  if to_regclass('cron.job') is null
     or to_regclass('vault.decrypted_secrets') is null
     or to_regclass('net.http_request_queue') is null then
    raise notice 'TaxOS worker was not scheduled. Verify pg_cron, pg_net and Vault are enabled.';
    return;
  end if;

  -- The worker invocation safely returns without making a request until both
  -- Vault secrets exist. Scheduling now means adding the secrets later is enough
  -- to activate the worker; no migration rerun is required.
  if not exists (
    select 1 from cron.job where jobname = 'taxos-legal-agent-worker'
  ) then
    perform cron.schedule(
      'taxos-legal-agent-worker',
      '* * * * *',
      'select private.invoke_tax_legal_agent_worker();'
    );
  end if;
end;
$schedule$;
