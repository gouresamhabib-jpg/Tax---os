# TaxOS client document vault setup

The document vault uses a **private** Supabase Storage bucket. Do not make this bucket public.

## Create the bucket

After the database migration has been reviewed and applied to the intended Supabase environment:

1. Open Supabase Dashboard → Storage → New bucket.
2. Name and bucket ID: `taxos-client-documents`.
3. Keep **Public bucket** turned off.
4. Set the maximum file size to **20 MB**.
5. Restrict MIME types to:
   - `application/pdf`
   - `image/png`
   - `image/jpeg`
   - `application/vnd.openxmlformats-officedocument.spreadsheetml.sheet`
   - `application/vnd.ms-excel`
   - `application/vnd.openxmlformats-officedocument.wordprocessingml.document`
   - `application/msword`

The migration creates the Storage RLS policies. The app uploads through the authenticated Storage API and opens files with short-lived signed URLs. Do not insert, update, or delete rows directly in `storage.objects`.

## Object path convention

Objects are stored under:

`<firm_uuid>/<client_uuid>/<document_uuid>/<sanitized_file_name>`

The Storage policies verify the document row, the uploader's active firm membership, and the tenant/client identifiers in the path. Downloads require an active firm member and a non-archived document metadata row.

## Supported first-release behavior

- Upload PDF, PNG/JPG, Excel, and Word documents up to 20 MB.
- Classify documents and optionally link them to a filing period.
- Record document date and optional expiry date.
- Highlight expired documents and documents expiring within 30 days.
- Open documents using a 60-second signed URL.
- Archive metadata to revoke access without permanently deleting the stored object.

No OCR, automatic extraction, public sharing, permanent deletion, or legal-retention automation is included yet.

## Deployment boundary

The migration is code only until explicitly applied. Creating the private bucket is a separate Storage configuration step. Apply neither to the hosted staging project without an explicit deployment instruction.
