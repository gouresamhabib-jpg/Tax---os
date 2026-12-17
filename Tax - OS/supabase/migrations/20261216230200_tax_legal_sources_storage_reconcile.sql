-- Reconcile the legal-source Storage bucket and member-read policy.
-- The Primary schema baseline did not include this bucket row or its object policy.

-- Reconcile the existing client-document vault Storage bucket and its policies.
-- The document metadata table exists in Primary, but the private bucket and object
-- policies were not created through the separate Dashboard/Storage setup step.
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values (
  'taxos-client-documents',
  'taxos-client-documents',
  false,
  20971520,
  array[
    'application/pdf',
    'image/png',
    'image/jpeg',
    'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
    'application/vnd.ms-excel',
    'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
    'application/msword'
  ]
)
on conflict (id) do update
set public = false,
    file_size_limit = excluded.file_size_limit,
    allowed_mime_types = excluded.allowed_mime_types;

drop policy if exists taxos_client_documents_insert on storage.objects;
create policy taxos_client_documents_insert
on storage.objects
for insert to authenticated
with check (
  bucket_id = 'taxos-client-documents'
  and case
    when split_part(name, '/', 1) ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}-- Privileges required by the server-side Legal Agent Edge Functions.
grant usage on schema taxos_prototype to service_role;

grant select
  on table taxos_prototype.firm_memberships,
             taxos_prototype.tax_knowledge_tax_types
  to service_role;

grant select, update
  on table taxos_prototype.tax_import_sources
  to service_role;

grant select, insert, update
  on table taxos_prototype.tax_import_candidates
  to service_role;

grant select, insert, update, delete
  on table taxos_prototype.tax_knowledge_documents
  to service_role;

grant insert
  on table taxos_prototype.tax_knowledge_document_tax_types
  to service_role;

grant select, insert, update
  on table taxos_prototype.tax_source_scan_runs
  to service_role;

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values (
  'tax-legal-sources',
  'tax-legal-sources',
  false,
  20971520,
  array['application/pdf','text/html','application/xhtml+xml']
)
on conflict (id) do update
set public = false,
    file_size_limit = excluded.file_size_limit,
    allowed_mime_types = excluded.allowed_mime_types;

drop policy if exists tax_legal_sources_upload_member on storage.objects;
create policy tax_legal_sources_upload_member
on storage.objects
for insert
to authenticated
with check (
  bucket_id = 'tax-legal-sources'
  and (storage.foldername(name))[1] in (
    select fm.firm_id::text
    from taxos_prototype.firm_memberships fm
    where fm.user_id = auth.uid()
      and fm.status = 'active'
  )
);

drop policy if exists tax_legal_sources_read_member on storage.objects;
create policy tax_legal_sources_read_member
on storage.objects for select to authenticated
using (
  bucket_id = 'tax-legal-sources'
  and (storage.foldername(name))[1] in (
    select fm.firm_id::text
    from taxos_prototype.firm_memberships fm
    where fm.user_id = auth.uid() and fm.status = 'active'
  )
);

     and split_part(name, '/', 2) ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}-- Privileges required by the server-side Legal Agent Edge Functions.
grant usage on schema taxos_prototype to service_role;

grant select
  on table taxos_prototype.firm_memberships,
             taxos_prototype.tax_knowledge_tax_types
  to service_role;

grant select, update
  on table taxos_prototype.tax_import_sources
  to service_role;

grant select, insert, update
  on table taxos_prototype.tax_import_candidates
  to service_role;

grant select, insert, update, delete
  on table taxos_prototype.tax_knowledge_documents
  to service_role;

grant insert
  on table taxos_prototype.tax_knowledge_document_tax_types
  to service_role;

grant select, insert, update
  on table taxos_prototype.tax_source_scan_runs
  to service_role;

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values (
  'tax-legal-sources',
  'tax-legal-sources',
  false,
  20971520,
  array['application/pdf','text/html','application/xhtml+xml']
)
on conflict (id) do update
set public = false,
    file_size_limit = excluded.file_size_limit,
    allowed_mime_types = excluded.allowed_mime_types;

drop policy if exists tax_legal_sources_upload_member on storage.objects;
create policy tax_legal_sources_upload_member
on storage.objects
for insert
to authenticated
with check (
  bucket_id = 'tax-legal-sources'
  and (storage.foldername(name))[1] in (
    select fm.firm_id::text
    from taxos_prototype.firm_memberships fm
    where fm.user_id = auth.uid()
      and fm.status = 'active'
  )
);

drop policy if exists tax_legal_sources_read_member on storage.objects;
create policy tax_legal_sources_read_member
on storage.objects for select to authenticated
using (
  bucket_id = 'tax-legal-sources'
  and (storage.foldername(name))[1] in (
    select fm.firm_id::text
    from taxos_prototype.firm_memberships fm
    where fm.user_id = auth.uid() and fm.status = 'active'
  )
);

     and split_part(name, '/', 3) ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}-- Privileges required by the server-side Legal Agent Edge Functions.
grant usage on schema taxos_prototype to service_role;

grant select
  on table taxos_prototype.firm_memberships,
             taxos_prototype.tax_knowledge_tax_types
  to service_role;

grant select, update
  on table taxos_prototype.tax_import_sources
  to service_role;

grant select, insert, update
  on table taxos_prototype.tax_import_candidates
  to service_role;

grant select, insert, update, delete
  on table taxos_prototype.tax_knowledge_documents
  to service_role;

grant insert
  on table taxos_prototype.tax_knowledge_document_tax_types
  to service_role;

grant select, insert, update
  on table taxos_prototype.tax_source_scan_runs
  to service_role;

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values (
  'tax-legal-sources',
  'tax-legal-sources',
  false,
  20971520,
  array['application/pdf','text/html','application/xhtml+xml']
)
on conflict (id) do update
set public = false,
    file_size_limit = excluded.file_size_limit,
    allowed_mime_types = excluded.allowed_mime_types;

drop policy if exists tax_legal_sources_upload_member on storage.objects;
create policy tax_legal_sources_upload_member
on storage.objects
for insert
to authenticated
with check (
  bucket_id = 'tax-legal-sources'
  and (storage.foldername(name))[1] in (
    select fm.firm_id::text
    from taxos_prototype.firm_memberships fm
    where fm.user_id = auth.uid()
      and fm.status = 'active'
  )
);

drop policy if exists tax_legal_sources_read_member on storage.objects;
create policy tax_legal_sources_read_member
on storage.objects for select to authenticated
using (
  bucket_id = 'tax-legal-sources'
  and (storage.foldername(name))[1] in (
    select fm.firm_id::text
    from taxos_prototype.firm_memberships fm
    where fm.user_id = auth.uid() and fm.status = 'active'
  )
);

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

drop policy if exists taxos_client_documents_select on storage.objects;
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

-- Privileges required by the server-side Legal Agent Edge Functions.
grant usage on schema taxos_prototype to service_role;

grant select
  on table taxos_prototype.firm_memberships,
             taxos_prototype.tax_knowledge_tax_types
  to service_role;

grant select, update
  on table taxos_prototype.tax_import_sources
  to service_role;

grant select, insert, update
  on table taxos_prototype.tax_import_candidates
  to service_role;

grant select, insert, update, delete
  on table taxos_prototype.tax_knowledge_documents
  to service_role;

grant insert
  on table taxos_prototype.tax_knowledge_document_tax_types
  to service_role;

grant select, insert, update
  on table taxos_prototype.tax_source_scan_runs
  to service_role;

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values (
  'tax-legal-sources',
  'tax-legal-sources',
  false,
  20971520,
  array['application/pdf','text/html','application/xhtml+xml']
)
on conflict (id) do update
set public = false,
    file_size_limit = excluded.file_size_limit,
    allowed_mime_types = excluded.allowed_mime_types;

drop policy if exists tax_legal_sources_upload_member on storage.objects;
create policy tax_legal_sources_upload_member
on storage.objects
for insert
to authenticated
with check (
  bucket_id = 'tax-legal-sources'
  and (storage.foldername(name))[1] in (
    select fm.firm_id::text
    from taxos_prototype.firm_memberships fm
    where fm.user_id = auth.uid()
      and fm.status = 'active'
  )
);

drop policy if exists tax_legal_sources_read_member on storage.objects;
create policy tax_legal_sources_read_member
on storage.objects for select to authenticated
using (
  bucket_id = 'tax-legal-sources'
  and (storage.foldername(name))[1] in (
    select fm.firm_id::text
    from taxos_prototype.firm_memberships fm
    where fm.user_id = auth.uid() and fm.status = 'active'
  )
);
