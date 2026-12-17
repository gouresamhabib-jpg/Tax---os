-- Reconcile the legal-source Storage bucket and member-read policy.
-- The Primary schema baseline did not include this bucket row or its object policy.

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
