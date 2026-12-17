-- Schedule the TaxOS legal-agent worker when Supabase Cron, pg_net and Vault
-- are enabled. Project URL and Secret Key are read from Vault, never hard-coded.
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
    raise warning 'TaxOS worker schedule skipped: Vault project URL or Secret Key is missing/invalid.';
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

-- Extension installation is managed from Supabase Dashboard. Do not fail the
-- entire migration when a project has not enabled the optional scheduler stack.
do $schedule$
begin
  if to_regclass('cron.job') is null
     or to_regclass('vault.decrypted_secrets') is null
     or to_regclass('net.http_request_queue') is null then
    raise notice 'TaxOS worker was not scheduled. Enable pg_cron, pg_net and Vault, add Vault secrets, then run the scheduling SQL.';
    return;
  end if;

  execute $sql$
    select cron.schedule(
      'taxos-legal-agent-worker',
      '* * * * *',
      'select private.invoke_tax_legal_agent_worker();'
    )
  $sql$;
end;
$schedule$;
