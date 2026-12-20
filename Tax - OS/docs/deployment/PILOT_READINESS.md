# TaxOS Office Pilot Readiness

**Status:** Preparation only — not approved for live client data  
**Target:** One accounting office using the current Flutter Web workspace with Supabase staging

## Current verified baseline (2026-12-20)

- GitHub default branch: `main`
- Latest main application/deployment commit before the current runtime work: `0ec88a2b96eaf3603b18ca005f04639d30d004be` (Legal Agent foundation merged in PR #26). PR #29 (team-management service-role grants) and PR #30 (disposable migration replay CI) are also merged.
- Main workflow run `50642600755` completed successfully: Dart format, analyze, tests, Supabase web configuration, Flutter Web build, artifact upload, and Cloudflare Pages deployment all passed.
- Supabase project: `taxos-staging` (`taaljzdumkcdjedsvqld`), active/healthy, PostgreSQL 17, `eu-west-1` region.
- Primary migration history currently records eight versions, including `20261220152321` for team-management service-role grants. The new disposable replay workflow failed at `20261128120000_private_rls_helpers.sql`: the repository's historical migrations do not create the existing `taxos_prototype` schema, and the five baseline marker files are no-op markers. A real schema baseline and successful clean replay are required before any further production migration or migration-history repair.
- Active Edge Function on Primary: `team-management`, JWT verification enabled. Legal Agent Edge Functions are not yet deployed.
- Cloudflare Pages project `taxos-office` is deployed successfully. Current deployment: `https://2c0ea2fe.taxos-office.pages.dev`. A stable custom domain and Cloudflare Access policy have not yet been verified.
- The current app has email/password sign-in, account creation, password reset, first-office onboarding, clients, assignments, tasks, documents, calendar, dashboard, team management, and in-app notifications.

## Release gates — all required before live client data

### 1. Identity and access

- [ ] Decide whether this staging project will be used for the office pilot or create a separate production project before any commercial use.
- [ ] Create and verify the office owner's account.
- [ ] Disable public sign-ups in hosted Supabase Auth after the owner account exists. Hiding the sign-up button in Flutter is not a security control.
- [ ] Enable email confirmation and verify sign-in behavior for confirmed and unconfirmed accounts.
- [ ] Configure custom SMTP for Auth emails; test invite, confirmation, and password-reset messages end-to-end.
- [ ] Configure the deployed app URL as the Auth Site URL and add only the exact required redirect URLs.
- [ ] Enable leaked-password protection in Supabase Auth.
- [ ] Verify that suspended/revoked users lose access after session/token refresh; document the expected session-revocation window.

### 2. Database and application security

- [ ] Review the exposed `taxos_prototype.list_firm_members(uuid)` SECURITY DEFINER warning. Confirm the Flutter app and Edge Function no longer call it; then revoke direct client EXECUTE or remove/move the obsolete RPC in a reviewed migration.
- [ ] Re-run Supabase Security Advisors and confirm no unresolved critical findings. Record any accepted warnings and their rationale.
- [ ] Test tenant isolation with two separate firms and users: no cross-firm reads, writes, document access, notifications, or team-directory leakage.
- [ ] Verify RLS on every exposed application table and private Storage object access.
- [ ] Verify no service-role or secret key is included in Flutter source, build artifacts, repository variables, or browser requests. Only the publishable key may be present in the client.
- [ ] Test document upload, signed URL open/expiry, metadata edits, and unauthorized cross-client/cross-firm access.
- [ ] Confirm backups and a tested restore procedure before production use.

### 3. Hosting and deployment

Recommended pilot hosting: **Cloudflare Pages + Cloudflare Access**.

- [ ] Create the Pages project and configure a stable office URL.
- [ ] Put the site behind Cloudflare Access; allow only named office users. A hard-to-guess URL is not access control.
- [ ] Configure deployment credentials as GitHub Actions secrets; never commit them.
- [ ] Configure build-time variables for Supabase URL, publishable key, and schema. Do not add service-role credentials.
- [ ] Deploy only after the Access policy is active; verify the site is blocked from an unauthenticated browser before sharing the URL.
- [ ] Verify Flutter web deep links, refresh behavior, Arabic RTL, English LTR, and desktop/mobile browser layouts.

**Important:** GitHub Actions now publishes the Flutter Web build to the Cloudflare Pages project `taxos-office` from `main`. The current deployment URL is listed above. Do not share it with office users until the Access policy, stable office URL, and Auth redirect settings are verified.

### 4. Office workflow acceptance test

Use test clients and test identities first.

- [ ] Owner signs in and creates the office.
- [ ] Owner invites one employee and one reviewer; each receives and accepts the invitation.
- [ ] Owner creates a client and assigns a primary responsible accountant.
- [ ] Employee creates/updates a task with assignee, reviewer, priority, and due date.
- [ ] Reviewer receives the ready-for-review notification and can complete the review workflow.
- [ ] Dashboard, employee workload, calendar, client details, and reports agree on task status and due dates.
- [ ] Due-today, due-tomorrow, and overdue notifications run in `Africa/Cairo` and do not duplicate.
- [ ] Realtime unread badge updates for the intended recipient only.
- [ ] Suspension/revocation prevents the former member from accessing firm data.
- [ ] Repeat the workflow in Arabic and English.

### 5. Controlled pilot data onboarding

- [ ] Import a small, approved sample of clients only after access tests pass.
- [ ] Validate client names, tax registration identifiers, contact details, responsible staff, and duplicates before import.
- [ ] Assign every client a primary responsible employee and a backup/reviewer where applicable.
- [ ] Add only current open tasks and verified due dates. Do not infer statutory deadlines.
- [ ] Keep the existing office process as the system of record during the initial parallel-run period.
- [ ] Expand to the full client list only after the office owner signs off on the pilot results.

## Known open issues from the current staging review

1. Supabase Security Advisor warning: `list_firm_members(p_firm_id uuid)` is executable by authenticated users as a SECURITY DEFINER function in the exposed `taxos_prototype` schema. This must be reviewed and resolved or explicitly justified before live data.
2. Supabase Auth leaked-password protection is disabled.
3. Five RLS policies have an Auth init-plan performance warning. This is a performance optimization item, not evidence of a tenant-isolation failure; review before scale.
4. Auth email delivery and team invitation delivery have not been verified with real external recipients.
5. Cloudflare Pages deployment is active, but a stable custom domain and verified Cloudflare Access policy are still outstanding.
6. The GitHub repository's `main` branch currently has no branch protection/ruleset. Enable required checks before treating the repository as a production release process.
7. Legal Agent runtime changes are in draft PR #27. The worker schedule, import lease, audit trigger, and Legal Agent Edge Functions are not active in Primary. The two Vault secrets needed by the worker are absent; `pg_cron` and `pg_net` are available but not installed. The baseline replay now passes; PR #27's full runtime replay and Flutter quality/build checks are being revalidated against the updated main branch.

## Pilot exit criteria

The pilot is ready to receive real office data only when identity controls, tenant-isolation tests, document access tests, notification tests, hosting access restrictions, and owner acceptance tests are all complete. A green Flutter build alone is not a production-readiness sign-off.
