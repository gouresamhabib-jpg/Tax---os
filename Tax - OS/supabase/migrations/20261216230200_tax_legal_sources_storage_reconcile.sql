-- Reconcile the legal-source Storage bucket and member-read policy.
-- The Primary schema baseline did not include this bucket row or its object policy.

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
