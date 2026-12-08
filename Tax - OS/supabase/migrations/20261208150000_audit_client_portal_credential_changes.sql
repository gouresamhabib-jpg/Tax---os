-- Record first-time setup versus updates for client portal credentials.
-- Audit metadata contains portal identifiers only, never usernames or passwords.
create or replace function private.save_client_portal_credentials(
  p_firm_id uuid,
  p_client_id uuid,
  p_credentials jsonb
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
  v_old_payload jsonb := '{}'::jsonb;
  v_credential_id uuid;
  v_is_create boolean := false;
  v_changed_portals text[] := array[]::text[];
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
    where item.key not in (
      'invoice_email', 'invoice_password',
      'old_username', 'old_password',
      'new_username', 'new_password'
    )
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
  where membership.firm_id = p_firm_id
    and membership.user_id = auth.uid()
    and membership.status = 'active'
  limit 1;
  if v_membership_id is null then
    raise exception 'Active firm membership required' using errcode = '42501';
  end if;

  if not exists (
    select 1 from taxos_prototype.clients client
    where client.firm_id = p_firm_id and client.id = p_client_id
  ) then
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

  select credentials.id, credentials.vault_secret_id
    into v_credential_id, v_secret_id
  from taxos_prototype.client_portal_credentials credentials
  where credentials.firm_id = p_firm_id and credentials.client_id = p_client_id
  for update;

  if v_secret_id is null then
    v_is_create := true;
    v_changed_portals := array_remove(array[
      case when coalesce(v_payload ->> 'invoice_email', '') <> ''
          or coalesce(v_payload ->> 'invoice_password', '') <> '' then 'e_invoice' end,
      case when coalesce(v_payload ->> 'old_username', '') <> ''
          or coalesce(v_payload ->> 'old_password', '') <> '' then 'old_tax_portal' end,
      case when coalesce(v_payload ->> 'new_username', '') <> ''
          or coalesce(v_payload ->> 'new_password', '') <> '' then 'new_tax_portal' end
    ], null);

    v_secret_id := vault.create_secret(
      v_payload::text, v_secret_name,
      'Encrypted TaxOS portal credentials for one client', null
    );
    insert into taxos_prototype.client_portal_credentials (
      firm_id, client_id, vault_secret_id,
      created_by_membership_id, updated_by_membership_id
    ) values (
      p_firm_id, p_client_id, v_secret_id,
      v_membership_id, v_membership_id
    )
    returning id into v_credential_id;
  else
    select decrypted.decrypted_secret::jsonb into v_old_payload
    from vault.decrypted_secrets decrypted
    where decrypted.id = v_secret_id;

    v_changed_portals := array_remove(array[
      case when
        coalesce(v_old_payload ->> 'invoice_email', '') is distinct from coalesce(v_payload ->> 'invoice_email', '')
        or coalesce(v_old_payload ->> 'invoice_password', '') is distinct from coalesce(v_payload ->> 'invoice_password', '')
        then 'e_invoice' end,
      case when
        coalesce(v_old_payload ->> 'old_username', '') is distinct from coalesce(v_payload ->> 'old_username', '')
        or coalesce(v_old_payload ->> 'old_password', '') is distinct from coalesce(v_payload ->> 'old_password', '')
        then 'old_tax_portal' end,
      case when
        coalesce(v_old_payload ->> 'new_username', '') is distinct from coalesce(v_payload ->> 'new_username', '')
        or coalesce(v_old_payload ->> 'new_password', '') is distinct from coalesce(v_payload ->> 'new_password', '')
        then 'new_tax_portal' end
    ], null);

    perform vault.update_secret(
      v_secret_id, v_payload::text, v_secret_name,
      'Encrypted TaxOS portal credentials for one client', null
    );
    update taxos_prototype.client_portal_credentials
    set updated_by_membership_id = v_membership_id, updated_at = now()
    where firm_id = p_firm_id and client_id = p_client_id
    returning id into v_credential_id;
  end if;

  if cardinality(v_changed_portals) > 0 then
    insert into taxos_prototype.client_activity_events (
      firm_id, client_id, event_type, title_ar, title_en,
      description, actor_membership_id, entity_table, entity_id, metadata
    ) values (
      p_firm_id, p_client_id,
      case when v_is_create then 'portal_credentials_created' else 'portal_credentials_updated' end,
      case when v_is_create
        then 'إضافة بيانات دخول البوابات الإلكترونية'
        else 'تعديل بيانات دخول البوابات الإلكترونية' end,
      case when v_is_create
        then 'Electronic portal credentials added'
        else 'Electronic portal credentials updated' end,
      case when v_is_create
        then 'تمت إضافة بيانات الدخول المشفرة للبوابات المحددة.'
        else 'تم تعديل بيانات الدخول المشفرة للبوابات المحددة.' end,
      v_membership_id, 'client_portal_credentials', v_credential_id,
      jsonb_build_object(
        'change_type', case when v_is_create then 'created' else 'updated' end,
        'portals', to_jsonb(v_changed_portals)
      )
    );
  end if;

  return jsonb_build_object(
    'saved', true,
    'changed', cardinality(v_changed_portals) > 0,
    'changed_portals', to_jsonb(v_changed_portals)
  );
end;
$$;

revoke all on function private.save_client_portal_credentials(uuid, uuid, jsonb)
  from public, anon;
grant execute on function private.save_client_portal_credentials(uuid, uuid, jsonb)
  to authenticated;
