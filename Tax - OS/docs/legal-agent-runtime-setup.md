# TaxOS Legal Agent Runtime Setup

This runbook is for the **Primary** Supabase project. It does not deploy anything by itself.

## 1. Enable the required database extensions

In Supabase Dashboard → Database → Extensions, enable:

- pg_cron
- pg_net
- Vault (supabase_vault)

The scheduling migration intentionally skips creating the cron job if these extensions are not enabled yet.

## 2. Store the project URL and Secret Key in Vault

Run this in the SQL Editor for the target project. Do not commit the actual Secret Key to Git or paste it into chat.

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

Both handlers independently validate the project Secret Key in the `apikey` header. The import endpoint remains JWT-protected and authorizes the signed-in firm manager.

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
