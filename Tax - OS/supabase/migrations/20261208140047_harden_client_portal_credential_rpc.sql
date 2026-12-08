-- Keep the public RPC entry points invoker-only; keep privileged Vault access
-- in the non-exposed private schema and explicitly deny direct table access.
create policy client_portal_credentials_deny_direct_access
on taxos_prototype.client_portal_credentials
for all to authenticated
using (false)
with check (false);

create or replace function private.get_client_portal_credentials(
  p_firm_id uuid, p_client_id uuid
)
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, taxos_prototype, private, vault, auth
as $$
declare
  v_secret_id uuid;
  v_secret text;
begin
  if auth.uid() is null then
    raise exception 'Authentication required' using errcode = '42501';
  end if;
  if not private.is_firm_manager(p_firm_id) then
    raise exception 'Manager access required to view client portal credentials' using errcode = '42501';
  end if;
  select credentials.vault_secret_id into v_secret_id
  from taxos_prototype.client_portal_credentials credentials
  where credentials.firm_id = p_firm_id and credentials.client_id = p_client_id;
  if v_secret_id is null then return '{}'::jsonb; end if;
  select decrypted.decrypted_secret into v_secret
  from vault.decrypted_secrets decrypted
  where decrypted.id = v_secret_id;
  if v_secret is null then return '{}'::jsonb; end if;
  return v_secret::jsonb;
end;
$$;

create or replace function private.save_client_portal_credentials(
  p_firm_id uuid, p_client_id uuid, p_credentials jsonb
)
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, taxos_prototype, private, vault, auth
as $$
declare
  v_membership_id uuid;
  v_secret_id uuid;
  v_secret_name text;
  v_payload jsonb;
begin
  if auth.uid() is null then
    raise exception 'Authentication required' using errcode = '42501';
  end if;
  if not private.is_firm_manager(p_firm_id) then
    raise exception 'Manager access required to update client portal credentials' using errcode = '42501';
  end if;
  if p_credentials is null or jsonb_typeof(p_credentials) <> 'object' then
    raise exception 'Credentials payload must be a JSON object' using errcode = '22023';
  end if;
  if exists (
    select 1 from jsonb_object_keys(p_credentials) item(key)
    where item.key not in ('invoice_email', 'invoice_password', 'old_username', 'old_password', 'new_username', 'new_password')
  ) then
    raise exception 'Unsupported credential field' using errcode = '22023';
  end if;
  if exists (
    select 1 from jsonb_each(p_credentials) item(key, value)
    where jsonb_typeof(item.value) not in ('string', 'null')
  ) then
    raise exception 'Credential values must be strings or null' using errcode = '22023';
  end if;
  select membership.id into v_membership_id
  from taxos_prototype.firm_memberships membership
  where membership.firm_id = p_firm_id and membership.user_id = auth.uid() and membership.status = 'active'
  limit 1;
  if v_membership_id is null then
    raise exception 'Active firm membership required' using errcode = '42501';
  end if;
  if not exists (select 1 from taxos_prototype.clients client where client.firm_id = p_firm_id and client.id = p_client_id) then
    raise exception 'Client not found in this firm' using errcode = 'P0002';
  end if;
  v_payload := jsonb_build_object(
    'invoice_email', coalesce(p_credentials ->> 'invoice_email', ''),
    'invoice_password', coalesce(p_credentials ->> 'invoice_password', ''),
    'old_username', coalesce(p_credentials ->> 'old_username', ''),
    'old_password', coalesce(p_credentials ->> 'old_password', ''),
    'new_username', coalesce(p_credentials ->> 'new_username', ''),
    'new_password', coalesce(p_credentials ->> 'new_password', '')
  );
  v_secret_name := 'taxos-client-portals-' || p_firm_id::text || '-' || p_client_id::text;
  select credentials.vault_secret_id into v_secret_id
  from taxos_prototype.client_portal_credentials credentials
  where credentials.firm_id = p_firm_id and credentials.client_id = p_client_id
  for update;
  if v_secret_id is null then
    v_secret_id := vault.create_secret(v_payload::text, v_secret_name, 'Encrypted TaxOS portal credentials for one client', null);
    insert into taxos_prototype.client_portal_credentials (
      firm_id, client_id, vault_secret_id, created_by_membership_id, updated_by_membership_id
    ) values (p_firm_id, p_client_id, v_secret_id, v_membership_id, v_membership_id);
  else
    perform vault.update_secret(v_secret_id, v_payload::text, v_secret_name, 'Encrypted TaxOS portal credentials for one client', null);
    update taxos_prototype.client_portal_credentials
    set updated_by_membership_id = v_membership_id, updated_at = now()
    where firm_id = p_firm_id and client_id = p_client_id;
  end if;
  insert into taxos_prototype.client_activity_events (
    firm_id, client_id, event_type, title_ar, title_en, description,
    actor_membership_id, entity_table, entity_id, metadata
  )
  select p_firm_id, p_client_id, 'portal_credentials_updated',
    'تحديث بيانات دخول البوابات الإلكترونية', 'Electronic portal credentials updated',
    'تم تحديث بيانات الدخول المشفرة للبوابات الإلكترونية.',
    v_membership_id, 'client_portal_credentials', credentials.id,
    jsonb_build_object('portals', jsonb_build_array('e_invoice', 'old_tax_portal', 'new_tax_portal'))
  from taxos_prototype.client_portal_credentials credentials
  where credentials.firm_id = p_firm_id and credentials.client_id = p_client_id;
  return jsonb_build_object('saved', true);
end;
$$;

revoke all on function taxos_prototype.get_client_portal_credentials(uuid, uuid) from public, anon, authenticated;
revoke all on function taxos_prototype.save_client_portal_credentials(uuid, uuid, jsonb) from public, anon, authenticated;
create or replace function taxos_prototype.get_client_portal_credentials(p_firm_id uuid, p_client_id uuid)
returns jsonb language sql security invoker
set search_path = pg_catalog, taxos_prototype, private, auth
as $$ select private.get_client_portal_credentials(p_firm_id, p_client_id); $$;
create or replace function taxos_prototype.save_client_portal_credentials(p_firm_id uuid, p_client_id uuid, p_credentials jsonb)
returns jsonb language sql security invoker
set search_path = pg_catalog, taxos_prototype, private, auth
as $$ select private.save_client_portal_credentials(p_firm_id, p_client_id, p_credentials); $$;
revoke all on function private.get_client_portal_credentials(uuid, uuid) from public, anon;
revoke all on function private.save_client_portal_credentials(uuid, uuid, jsonb) from public, anon;
grant usage on schema private to authenticated;
grant execute on function private.get_client_portal_credentials(uuid, uuid) to authenticated;
grant execute on function private.save_client_portal_credentials(uuid, uuid, jsonb) to authenticated;
grant execute on function taxos_prototype.get_client_portal_credentials(uuid, uuid) to authenticated;
grant execute on function taxos_prototype.save_client_portal_credentials(uuid, uuid, jsonb) to authenticated;
notify pgrst, 'reload schema';
