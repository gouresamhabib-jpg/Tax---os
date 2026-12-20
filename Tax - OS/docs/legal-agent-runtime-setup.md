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
> The repository contains historical migrations from `20260717100000` through `20261216180000`, followed by five no-op marker files matching the Primary baseline versions. Those marker files are intentionally empty because the preceding historical migrations are the source of truth for fresh database replay. PR #27 currently adds runtime migrations `20261220160000`, `20261220161000`, and `20261220162000`. These three versions are intentionally ordered after the two later migrations already recorded in Primary. The runtime migrations therefore do not sort ahead of the current hosted baseline.
>
> **Do not run `supabase db push` or `migration repair` against Primary yet.** First require the disposable GitHub migration-replay workflow to pass. Then compare the complete schema produced by replay with Primary and confirm every pre-baseline migration's effects are present. Only after that verification should the older local migration versions be marked as applied in Primary's migration history; that history repair is a separate production tracking change and has not been performed.
>
> `migration repair` changes only the migration-history table; it does not execute or validate SQL. Live schema checks show that Primary already has the job queue, source-scan tables, worker lease column, claim/enqueue RPCs, and private heartbeat/stale-job recovery functions. It is still missing the candidate import-lease columns and `importing` status, the append-only job-event trigger, the exposed stale-job recovery RPC, and the scheduled cron job.
>
> This runbook describes the runtime prerequisites only. It is not authorization to change the Primary database.

This runbook is for the **Primary** Supabase project. It does not deploy anything by itself.

The Legal Agent foundation was merged into `main` through PR #26. This branch is now based on the updated `main` tree and contains the runtime-only changes plus the five no-op migration markers that match Primary's baseline history.

## Storage transfer status

The Storage transfer to Primary has been completed and was verified:

- Primary contains 42 objects in the private `tax-legal-sources` bucket (56,987,531 bytes).
- Primary contains 1 object in the private `taxos-client-documents` bucket (1,267,175 bytes).
- Total: 43 objects, 58,254,706 bytes (about 55.6 MiB).
- The transferred objects were SHA-256 verified against the source copies. Keep the old project's objects untouched until the new project has passed end-to-end download and upload checks.

Migration `20261220162000_tax_legal_sources_storage_reconcile.sql` creates/reconciles the private buckets and policies; it does **not** transfer file bytes. Do not rerun a data transfer merely because this migration exists.

## Local migration replay

The **Supabase migration replay** workflow now runs automatically for pull requests and pushes to `main` whenever database migrations, seeds, or Supabase configuration change. It copies `database/migrations/*.sql` into `supabase/migrations/`, starts a disposable local Supabase stack, and runs `supabase db reset` with the configured seed. It does not connect to Primary. The older manual replay job in the Flutter workflow remains available for an explicit rerun.

## Preflight validation

The GitHub workflow `Supabase Edge Function checks` runs `deno check` on the worker, discovery, and import functions for pull requests and pushes to `main`. A successful Flutter build alone does not validate these Deno functions.

## 1. Enable the required database extensions

Live preflight on Primary (`taaljzdumkcdjedsvqld`) found:

- Vault (`supabase_vault`) is installed.
- `pg_cron` is not installed.
- `pg_net` is not installed.
- `cron.job` and `net.http_request_queue` are not present.

Enable only the missing extensions, `pg_cron` and `pg_net`, in Supabase Dashboard → Database → Extensions. Do not reinstall Vault. Recheck the extension objects after enabling them.

The scheduling migration (`20261220161000_schedule_tax_legal_agent_worker.sql`) intentionally skips creating the cron job if these extensions or Vault secrets are not ready yet.

## 2. Store the project URL and Secret Key in Vault

Live preflight found neither `taxos_supabase_url` nor `taxos_supabase_secret_key` in Primary's Vault. Create these two secrets after the missing extensions are enabled. Run this in the SQL Editor for the target project. Do not commit the actual Secret Key to Git or paste it into chat.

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

The checked-in `supabase/config.toml` sets `verify_jwt = false` only for the worker and discovery endpoints. When deploying with the Supabase CLI, deploy from this project directory so those settings are applied. If deploying through the Dashboard, confirm that JWT verification is disabled for these two functions only.

The worker and discovery handlers independently validate the project Secret Key in the `apikey` header. They read the current default secret key from the Edge Function runtime's `SUPABASE_SECRET_KEYS` JSON environment variable (with a legacy service-role fallback). Confirm that the deployed runtime exposes the current default secret key under `SUPABASE_SECRET_KEYS.default`; if it does not, configure that function secret through Supabase's secure function-secrets workflow. Do not paste the key into Git or chat. The import endpoint remains JWT-protected and authorizes the signed-in firm manager.

Do not add an `Authorization: Bearer sb_secret_...` header. Secret API keys belong in `apikey` only.

## 4. Create or refresh the schedule

If the scheduling migration ran before the extensions and Vault secrets were ready, run this after completing steps 1 and 2:

```sql
select cron.schedule(
  'taxos-legal-agent-worker',
  '* * * * *',
  'select private.invoke_tax_legal_agent_worker();'
);
```

The same job name updates the existing job rather than creating a second named schedule.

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

Do not invoke the worker against production customer sources until the deployed functions, Vault secrets, and cron schedule have been independently verified.
