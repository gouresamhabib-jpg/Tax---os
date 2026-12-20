create or replace function private.invoke_tax_legal_agent_worker()
returns bigint
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_secret_key text;
  v_service_role_key text;
  v_url text;
  v_headers jsonb;
  v_request_id bigint;
begin
  select decrypted_secret into v_secret_key
  from vault.decrypted_secrets
  where name = 'taxos_supabase_secret_key'
  limit 1;

  select decrypted_secret into v_service_role_key
  from vault.decrypted_secrets
  where name = 'taxos_service_role_key'
  limit 1;

  select decrypted_secret into v_url
  from vault.decrypted_secrets
  where name = 'taxos_supabase_url'
  limit 1;

  if v_url is null or v_url !~ '^https://[a-z0-9-]+[.]supabase[.]co/?$' then
    raise warning 'TaxOS worker invocation skipped: Supabase URL secret is missing or invalid.';
    return null;
  end if;

  if coalesce(length(v_secret_key), 0) > 0 then
    v_headers := jsonb_build_object(
      'Content-Type', 'application/json',
      'apikey', v_secret_key
    );
  elsif coalesce(length(v_service_role_key), 0) > 0 then
    v_headers := jsonb_build_object(
      'Content-Type', 'application/json',
      'Authorization', 'Bearer ' || v_service_role_key
    );
  else
    raise warning 'TaxOS worker invocation skipped: neither supported worker key is present in Vault.';
    return null;
  end if;

  select net.http_post(
    url := rtrim(v_url, '/') || '/functions/v1/tax-legal-agent-worker',
    body := '{}'::jsonb,
    headers := v_headers,
    timeout_milliseconds := 15000
  ) into v_request_id;

  return v_request_id;
end;
$$;
