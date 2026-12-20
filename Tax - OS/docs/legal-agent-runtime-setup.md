# TaxOS Legal Agent Runtime — Primary

**Status (20 December 2026):** Runtime database migrations are applied to Primary and the four Legal Agent Edge Functions are deployed. The worker is **not scheduled yet** because `pg_cron` and `pg_net` are available but not installed.

## Primary project

- Project: `taxos-staging`
- Project ID: `taaljzdumkcdjedsvqld`
- Region: `eu-west-1`
- PR #27 merged to `main` as commit `71347371bbdc72897a67c25c20b945cfabf05aa4`.

## Migration history

The Primary project now records 12 migration versions:

| Version | Purpose |
|---|---|
| `20261216224724` | TaxOS schema baseline marker |
| `20261216225408` | Security functions baseline marker |
| `20261216225414` | Security triggers baseline marker |
| `20261216225423` | RLS baseline marker |
| `20261216225452` | Authenticated grants baseline marker |
| `20261220133453` | Private Storage bucket policies |
| `20261220150140` | Expose `taxos_prototype` API schema |
| `20261220152321` | Team-management service-role grants |
| `20261220162315` | Harden knowledge-document update policy |
| `20261220162318` | Legal Agent worker runtime and queue audit |
| `20261220162321` | Worker invoker and guarded schedule |
| `20261220162323` | Legal-source Storage reconciliation |

The four runtime migrations were applied in order with Supabase's migration operation. Their repository filenames use the exact Primary version prefixes. No `supabase db push` or `migration repair` was used.

## Verified runtime state

- Candidate import leases are present: `processing_started_at`, `processing_token`, `importing` status, and lease index.
- Job status changes are recorded by the append-only audit trigger.
- The job-event foreign key uses `ON DELETE RESTRICT`, preserving the audit trail.
- `service_role` has only `SELECT` and `UPDATE` on `tax_agent_jobs`; no direct insert/delete/truncate access. It has no direct privileges on `tax_agent_job_events`.
- Worker RPC execution is granted to `service_role`; authenticated users cannot execute the enqueue/recovery RPCs.
- Both Storage buckets remain private: 42 objects in `tax-legal-sources` and 1 object in `taxos-client-documents`. The existing 43 objects were not re-transferred.
- The Vault URL secret `taxos_supabase_url` matches this Primary project. The existing `taxos_service_role_key` secret contains the current `sb_secret_` key. The invoker prefers `taxos_supabase_secret_key` if present and otherwise uses the existing secret; no key value is stored in Git or this document.

## Deployed Edge Functions

All four functions are active on Primary:

| Function | JWT verification | Handler authentication |
|---|---:|---|
| `tax-legal-agent-worker` | Off | Validates project Secret Key in `apikey` |
| `tax-source-discovery` | Off | Validates worker Secret Key or signed-in manager |
| `tax-source-import` | On | Signed-in manager |
| `tax-document-extract` | On | Signed-in manager |

The existing `team-management` function remains active with JWT verification enabled. Deno type-check passed in GitHub Actions run `50649452992`; the full disposable migration replay passed in run `50649453043`.

## Remaining activation: pg_cron and pg_net

Live preflight confirms Vault is installed, but `pg_cron` and `pg_net` are not installed. The scheduling migration therefore created/replaced `private.invoke_tax_legal_agent_worker()` but did not create a cron job.

1. In Supabase Dashboard → Database → Extensions, enable `pg_cron` and `pg_net`. Do not reinstall Vault.
2. Verify the extension objects:

```sql
select
  to_regclass('cron.job') as cron_jobs,
  to_regclass('net.http_request_queue') as net_queue,
  to_regclass('vault.decrypted_secrets') as vault_secrets;
```

3. Check whether the job already exists:

```sql
select jobid, jobname, schedule, active
from cron.job
where jobname = 'taxos-legal-agent-worker';
```

4. Only if no job exists, create it:

```sql
select cron.schedule(
  'taxos-legal-agent-worker',
  '* * * * *',
  'select private.invoke_tax_legal_agent_worker();'
);
```

5. Recheck `cron.job` and monitor the first worker run before leaving the schedule active.

**Source activation boundary:** Primary currently has one active monitored source, the Egyptian Tax Authority homepage (`www.eta.gov.eg`), and its next scan is overdue. Enabling the schedule will begin discovery against that source. Discovery creates candidates for manager review; it does not automatically import documents. Confirm the source URL and allowlist before enabling the schedule.

## Current Legal Knowledge Center data

As of 20 December 2026:

- 42 knowledge documents; 41 have extracted text.
- 1 scanned PDF has no extractable text and requires OCR.
- 0 verified documents and 0 structured article records.
- 178 import candidates, 1 historical scan run, and 0 queued agent jobs.

The current extractor handles digital-text PDFs only. OCR provider integration, article segmentation/approval, embeddings, and semantic retrieval are not live yet. Unverified documents must not be treated as authoritative legal research material.

## Storage transfer

The Storage transfer to Primary was completed and SHA-256 verified:

- `tax-legal-sources`: 42 objects, 56,987,531 bytes.
- `taxos-client-documents`: 1 object, 1,267,175 bytes.
- Total: 43 objects, 58,254,706 bytes (about 55.6 MiB).

The Storage reconciliation migration changes bucket settings and policies only; it does not transfer file bytes. Keep the old project's objects untouched until end-to-end download/upload checks are complete.

## Safety notes

- Do not run `supabase db push` or `migration repair` against Primary. The migration history is now aligned to the applied runtime versions.
- Do not invoke the worker manually until the extensions, deployed functions, Vault entries, and source allowlist have been checked.
- Do not enable the cron schedule before confirming that the overdue ETA source is intended to be monitored.
- Scanned PDFs still need an OCR provider and credential. No OCR processing has been performed.
