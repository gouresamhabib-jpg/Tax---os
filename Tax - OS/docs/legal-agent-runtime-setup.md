# TaxOS Legal Agent Runtime Setup

> **Deployment hold — Primary migration history is not yet reconciled.**
>
> The current Primary project records these eight migration versions:
>
> - `20261216224724 taxos_prototype_schema_baseline`
> - `20261216225408 taxos_security_functions_baseline`
> - `20261216225414 taxos_security_triggers_baseline`
> - `20261216225423 taxos_row_level_security_baseline`
> - `20261216225452 taxos_authenticated_access_grants`
> - `20261220133453 storage_private_bucket_access_policies`
> - `20261220150140 expose_taxos_prototype_api_schema`
> - `20261220152321 grant_team_management_service_role_access`
>
> The repository now includes versioned baseline migrations `20261124090000_taxos_firm_client_registry.sql` and `20261124100000_taxos_client_assignments_work_items.sql`, promoted from the reviewed prototype SQL. These create the `taxos_prototype` schema, firm/client tables, client assignments, work items, RLS policies, grants, and validation/history triggers before the later application migrations. The five no-op marker files still represent Primary's pre-existing hosted migration baseline; they are not schema DDL. A clean disposable replay including the new baseline passed in run `50644560350`. PR #27 adds the runtime migrations `20261220155000`, `20261220160000`, `20261220161000`, and `20261220162000`, ordered after Primary's current migration history. A clean disposable replay of the complete branch passed in run `50648414791`; later commits re-run the same checks.
>
> **Do not run `supabase db push` or `migration repair` against Primary yet.** The baseline is now versioned and its clean replay passed, but the runtime branch still needs its own full replay. Then compare the complete replayed schema with Primary and confirm the existing live objects, RLS policies, grants, and triggers match before reconciling Primary's migration history.
>
> `migration repair` changes only the migration-history table; it does not execute or validate SQL. Live schema checks show that Primary already has the job queue, source-scan tables, worker lease column, claim/enqueue RPCs, and private heartbeat/stale-job recovery functions. It is still missing the candidate import-lease columns and `importing` status, the append-only job-event trigger, the exposed stale-job recovery RPC, and the scheduled cron job.
>
> This runbook describes the runtime prerequisites only. It is not authorization to change the Primary database.

This runbook is for the **Primary** Supabase project. It does not deploy anything by itself.

The Legal Agent foundation was merged into `main` through PR #26. The firm/client schema baseline is now merged through PR #31. This branch is based on the updated `main` tree and contains the runtime changes plus the five no-op migration markers that match Primary's existing migration history.

## Storage transfer status

The Storage transfer to Primary has been completed and was verified:

- Primary contains 42 objects in the private `tax-legal-sources` bucket (56,987,531 bytes).
- Primary contains 1 object in the private `taxos-client-documents` bucket (1,267,175 bytes).
- Total: 43 objects, 58,254,706 bytes (about 55.6 MiB).
- The transferred objects were SHA-256 verified against the source copies. Keep the old project's objects untouched until the new project has passed end-to-end download and upload checks.

Migration `20261220162000_tax_legal_sources_storage_reconcile.sql` creates/reconciles the private buckets and policies; it does **not** transfer file bytes. Do not rerun a data transfer merely because this migration exists.

## Local migration replay

The **Supabase migration replay** workflow runs automatically for pull requests and pushes to `main` whenever database migrations, seeds, or Supabase configuration change. It copies `database/migrations/*.sql` into `supabase/migrations/`, starts a disposable local Supabase stack, and runs `supabase db reset` with the configured seed. It does not connect to Primary. The baseline replay passed in run `50644560350`. The complete runtime replay passed in run `50648414791`, including the policy hardening, queue worker runtime, scheduling guard, and Storage reconciliation migrations.

## Preflight validation

The GitHub workflow `Flutter quality checks` now runs `deno check` on the worker, discovery, import, and document-extraction functions for pull requests and pushes to `main`. A successful Flutter build alone does not validate these Deno functions.

## 6. Current Primary data snapshot (20 December 2026)

The current Legal Knowledge Center contains:

- 42 knowledge documents; 41 have extracted text and 1 scanned PDF requires OCR.
- 0 verified documents and 0 structured article records.
- 178 import candidates, 1 historical scan run, and 0 queued agent jobs.
- 1 active monitored source: the Egyptian Tax Authority homepage (`www.eta.gov.eg`), currently overdue for its next scan.

**Important:** enabling the cron schedule will start discovery against the configured ETA source. Discovery only records candidates for manager review; it does not automatically import them. Verify the source URL/allowlist before activating the schedule. Do not treat unverified documents or parsed article candidates as authoritative research material.

The current extractor handles digital-text PDFs only. OCR, article segmentation/approval, embeddings, and semantic retrieval remain separate follow-on work; do not describe those capabilities as live.

## 1. Enable the required database extensions

Live preflight on Primary (`taaljzdumkcdjedsvqld`) confirms Vault (`supabase_vault`) is installed, while `pg_cron` and `pg_net` are not installed. Enable `pg_cron` and `pg_net` in Supabase Dashboard → Database → Extensions before applying the scheduling migration. Do not reinstall Vault. The migration does not create or relocate platform-managed extensions; it creates the cron job only when the extension objects are present.

## 2. Verify the existing project URL and Secret Key in Vault

Live preflight confirms that Primary already has `taxos_supabase_url` and `taxos_service_role_key`. The URL secret matches `https://taaljzdumkcdjedsvqld.supabase.co`, and the existing key is a current `sb_secret_...` Secret Key (its value was not displayed). The scheduling migration prefers `taxos_supabase_secret_key` if present and falls back to the existing `taxos_service_role_key`, so no new secret is required. Do not reveal, copy into Git, or paste the key into chat. If the key is rotated, update the existing Vault secret securely.

```sql
select vault.create_secret(
  'https://taaljzdumkcdjedsvqld.supabase.co',
  'taxos_supabase_url'
);

select vault.create_secret(
  '<PASTE THE PROJECT SECRET KEY LOCALLY>',
  'taxos_supabase_secret_key'
);
```

Use the project's current `sb_secret_...` key. Do not use a publishable key.

## 3. Deploy the Edge Functions

Deploy these functions from this project:

- `tax-legal-agent-worker`
- `tax-source-discovery`
- `tax-source-import`
- `tax-document-extract`

The checked-in `supabase/config.toml` sets `verify_jwt = false` only for the worker and discovery endpoints. When deploying with the Supabase CLI, deploy from this project directory so those settings are applied. If deploying through the Dashboard, confirm that JWT verification is disabled for these two functions only.

The worker and discovery handlers independently validate the project Secret Key in the `apikey` header. They read the current default secret key from the Edge Function runtime's `SUPABASE_SECRET_KEYS` JSON environment variable (with a legacy service-role fallback). Confirm that the deployed runtime exposes the current default secret key under `SUPABASE_SECRET_KEYS.default`; if it does not, configure that function secret through Supabase's secure function-secrets workflow. Do not paste the key into Git or chat. The import endpoint remains JWT-protected and authorizes the signed-in firm manager.

Do not add an `Authorization: Bearer sb_secret_...` header. Secret API keys belong in `apikey` only.

## 4. Create or refresh the schedule

The scheduling migration creates the named job automatically once `pg_cron`, `pg_net`, and Vault are available. The existing Vault URL and Secret Key are already present. Check whether the job exists after applying the migration;

```sql
select cron.schedule(
  'taxos-legal-agent-worker',
  '* * * * *',
  'select private.invoke_tax_legal_agent_worker();'
);
```

The migration now creates the named job automatically. Do not run a manual `cron.schedule` unless the job is absent; check `cron.job` first to avoid duplicate schedules.

## 5. Verify without processing customer data

Check the scheduled job:

```sql
select jobid, jobname, schedule, active
from cron.job
where jobname = 'taxos-legal-agent-worker';
```

Check the runtime dependencies:

```sql
select
  to_regclass('cron.job') as cron_jobs,
  to_regclass('net.http_request_queue') as net_queue,
  to_regclass('vault.decrypted_secrets') as vault_secrets;
```

Do not invoke the worker against production customer sources until the deployed functions, Vault secrets, and cron schedule have been independently verified. Scanned PDFs still need a separate OCR provider and credential; the current document-extraction function handles digital-text PDFs and does not yet perform OCR.
