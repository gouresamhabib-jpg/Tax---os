-- Keep the service-to-service authentication contract aligned with Supabase:
-- verify_jwt=false for the worker, then validate the project Secret Key in apikey.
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
