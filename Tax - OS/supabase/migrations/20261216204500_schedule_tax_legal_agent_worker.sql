create or replace function private.invoke_tax_legal_agent_worker()
returns bigint
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_key text;
  v_request_id bigint;
begin
  select decrypted_secret into v_key
  from vault.decrypted_secrets
  where name = 'taxos_service_role_key'
  limit 1;

  if v_key is null or length(v_key) = 0 then
    return null;
  end if;

  select net.http_post(
    url := 'https://voisguartuzpcukwrhmn.supabase.co/functions/v1/tax-legal-agent-worker',
    body := '{}'::jsonb,
    headers := jsonb_build_object(
      'Content-Type', 'application/json',
      'Authorization', 'Bearer ' || v_key,
      'apikey', v_key
    ),
    timeout_milliseconds := 15000
  ) into v_request_id;
  return v_request_id;
end;
$$;

revoke all on function private.invoke_tax_legal_agent_worker() from public, anon, authenticated, service_role;

select cron.schedule(
  'taxos-legal-agent-worker',
  '* * * * *',
  'select private.invoke_tax_legal_agent_worker();'
);