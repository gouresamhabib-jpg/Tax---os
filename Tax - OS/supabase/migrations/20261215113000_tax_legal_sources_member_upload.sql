-- Allow authenticated members to upload original legal-source PDFs
-- into their own firm's private folder in the tax-legal-sources bucket.
create policy "tax_legal_sources_upload_member"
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
