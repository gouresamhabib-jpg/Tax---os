-- Tenant-isolated client document vault.
-- Storage objects remain private and are accessed only through authenticated RLS.

begin;

alter table taxos_prototype.tax_filing_periods
  add constraint tax_filing_periods_firm_client_id_unique
  unique (firm_id, client_id, id);

create table taxos_prototype.client_documents (
  id uuid primary key default gen_random_uuid(),
  firm_id uuid not null,
  client_id uuid not null,
  filing_period_id uuid,
  category text not null check (category in (
    'tax_return', 'tax_invoice', 'financial_statement', 'bank_statement',
    'payroll', 'contract', 'license', 'tax_notice', 'correspondence', 'other'
  )),
  title text not null check (length(btrim(title)) > 0),
  description text,
  original_file_name text not null check (length(btrim(original_file_name)) > 0),
  storage_path text,
  mime_type text not null,
  file_size_bytes bigint not null check (file_size_bytes > 0 and file_size_bytes <= 20971520),
  constraint client_documents_expiry_after_document_date_check
    check (document_date is null or expires_on is null or expires_on >= document_date),
  document_date date,
  expires_on date,
  uploaded_by_membership_id uuid not null,
  archived_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint client_documents_client_fk
    foreign key (firm_id, client_id)
    references taxos_prototype.clients (firm_id, id)
    on delete restrict,
  constraint client_documents_filing_period_fk
    foreign key (firm_id, client_id, filing_period_id)
    references taxos_prototype.tax_filing_periods (firm_id, client_id, id)
    on delete restrict,
  constraint client_documents_uploader_fk
    foreign key (firm_id, uploaded_by_membership_id)
    references taxos_prototype.firm_memberships (firm_id, id)
    on delete restrict,
  constraint client_documents_firm_id_id_unique unique (firm_id, id)
);

create unique index client_documents_storage_path_unique
  on taxos_prototype.client_documents (storage_path)
  where storage_path is not null;

create index client_documents_firm_client_created_idx
  on taxos_prototype.client_documents (firm_id, client_id, created_at desc)
  where archived_at is null;

create index client_documents_expiry_idx
  on taxos_prototype.client_documents (firm_id, expires_on)
  where archived_at is null and expires_on is not null;

create index client_documents_filing_period_idx
  on taxos_prototype.client_documents (firm_id, filing_period_id)
  where filing_period_id is not null and archived_at is null;

create or replace function taxos_prototype.set_client_document_updated_at()
returns trigger
language plpgsql
set search_path = pg_catalog
as $$
begin
  new.updated_at := now();
  return new;
end;
$$;

create trigger client_documents_updated_at
before update on taxos_prototype.client_documents
for each row execute function taxos_prototype.set_client_document_updated_at();

alter table taxos_prototype.client_documents enable row level security;

create policy client_documents_select_member
on taxos_prototype.client_documents
for select to authenticated
using (private.is_active_firm_member(firm_id));

create policy client_documents_insert_member
on taxos_prototype.client_documents
for insert to authenticated
with check (
  private.is_active_firm_member(firm_id)
  and exists (
    select 1
    from taxos_prototype.clients c
    where c.firm_id = client_documents.firm_id
      and c.id = client_documents.client_id
      and c.archived_at is null
  )
  and exists (
    select 1
    from taxos_prototype.firm_memberships m
    where m.firm_id = client_documents.firm_id
      and m.id = client_documents.uploaded_by_membership_id
      and m.user_id = auth.uid()
      and m.status = 'active'
  )
);

create policy client_documents_update_uploader_or_manager
on taxos_prototype.client_documents
for update to authenticated
using (
  private.is_active_firm_member(firm_id)
  and (
    private.is_firm_manager(firm_id)
    or exists (
      select 1
      from taxos_prototype.firm_memberships m
      where m.firm_id = client_documents.firm_id
        and m.id = client_documents.uploaded_by_membership_id
        and m.user_id = auth.uid()
        and m.status = 'active'
    )
  )
)
with check (private.is_active_firm_member(firm_id));

grant select, insert on taxos_prototype.client_documents to authenticated;
grant update (title, description, category, filing_period_id, document_date, expires_on, storage_path, archived_at)
  on taxos_prototype.client_documents to authenticated;
revoke delete on taxos_prototype.client_documents from authenticated;

-- Private Storage bucket is created separately through the Storage API / Dashboard.
-- The policy checks the path shape and the matching document row before allowing upload.
create policy taxos_client_documents_insert
on storage.objects
for insert to authenticated
with check (
  bucket_id = 'taxos-client-documents'
  and case
    when split_part(name, '/', 1) ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
     and split_part(name, '/', 2) ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
     and split_part(name, '/', 3) ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
    then exists (
      select 1
      from taxos_prototype.client_documents d
      join taxos_prototype.firm_memberships m
        on m.firm_id = d.firm_id
       and m.id = d.uploaded_by_membership_id
      where d.firm_id = split_part(name, '/', 1)::uuid
        and d.client_id = split_part(name, '/', 2)::uuid
        and d.id = split_part(name, '/', 3)::uuid
        and m.user_id = auth.uid()
        and m.status = 'active'
        and d.archived_at is null
        and d.storage_path is null
        and exists (
          select 1 from taxos_prototype.clients c
          where c.firm_id = d.firm_id
            and c.id = d.client_id
            and c.archived_at is null
        )
        and private.is_active_firm_member(d.firm_id)
    )
    else false
  end
);

create policy taxos_client_documents_select
on storage.objects
for select to authenticated
using (
  bucket_id = 'taxos-client-documents'
  and exists (
    select 1
    from taxos_prototype.client_documents d
    where d.storage_path = storage.objects.name
      and d.archived_at is null
      and private.is_active_firm_member(d.firm_id)
  )
);

comment on table taxos_prototype.client_documents is
  'Private client document metadata, tenant-scoped and optionally linked to a filing period. Files live in the private Supabase Storage bucket taxos-client-documents.';

commit;
