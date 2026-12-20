# TaxOS Office Pilot Readiness

**Status:** Preparation only — not approved for live client data  
**Target:** One accounting office using the current Flutter Web workspace with Supabase staging

## Current verified baseline (2026-12-20)

- GitHub default branch: `main`
- Current main commit at this readiness update: `b87550da31e945f7d543fb08af475019fed20082`.
- PR #27 (Legal Agent runtime) is merged. The runtime migrations are applied to Primary with versions `20261220162315`, `20261220162318`, `20261220162321`, and `20261220162323`.
- Latest main migration replay run `50649911674` completed successfully. Latest main Flutter quality/build/deployment run `50649911684` completed successfully: Dart format, analyze, tests, Supabase web configuration, Flutter Web build, artifact upload, and Cloudflare Pages deployment all passed.
- Supabase project: `taxos-staging` (`taaljzdumkcdjedsvqld`), active/healthy, PostgreSQL 17, `eu-west-1` region.
- Primary migration history contains 12 versions, including the five historical baseline markers, the Storage/API/team-management migrations, and the four Legal Agent runtime migrations. Do not run `supabase db push` or `migration repair`; the runtime migrations have already been applied and their version prefixes are aligned in the repository.
- Active Edge Functions on Primary: `team-management` (JWT on), `tax-legal-agent-worker` (JWT off; validates Secret Key), `tax-source-discovery` (JWT off; validates Secret Key or manager session), `tax-source-import` (JWT on), and `tax-document-extract` (JWT on).
- Worker runtime and service-role privileges are in place. The worker can read/update `tax_agent_jobs` but cannot insert/delete/truncate; it has no direct access to the append-only job-event table.
- Vault is installed; `taxos_supabase_url` matches Primary and the existing `taxos_service_role_key` contains the current Secret API Key. `pg_cron` and `pg_net` are available but not installed, so the worker is deployed but **not scheduled**.
- One active monitored source is configured: the Egyptian Tax Authority homepage (`www.eta.gov.eg`), currently overdue for its next scan. Enabling the worker schedule will begin discovery and create review candidates.
- Legal Knowledge Center: 42 documents, 41 with extracted text, 1 scanned PDF requiring OCR, 178 import candidates, 0 verified documents, 0 structured article records, and 0 queued agent jobs. OCR, article segmentation/approval, embeddings, and semantic retrieval are not live.
- Cloudflare Pages project `taxos-office` is deployed. Latest deployment URL: `https://d569b5cb.taxos-office.pages.dev`. A stable custom domain and Cloudflare Access policy have not yet been verified.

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

1. Supabase Auth leaked-password protection is disabled. Enable it before accepting live office accounts.
2. Security Advisor reports five RLS-enabled test tables in the `public` schema with no policies (`gate1_outbox_test`, `gate1_uuidv4_b3`, `gate1_uuidv4_test`, `gate1_uuidv7_b3`, `gate1_uuidv7_test`). No policy means default deny, but confirm these are test fixtures and decide whether to retain or remove them in a reviewed cleanup.
3. Performance Advisor reports 54 foreign keys without covering indexes, 15 RLS init-plan warnings, and 34 unused indexes. Treat these as scale/performance review items; do not drop indexes solely because the staging workload has not used them yet.
4. `pg_cron` and `pg_net` are not installed. The worker invoker is ready, but no cron job exists. Enable both extensions in Supabase Dashboard → Database → Extensions, then check `cron.job` and create `taxos-legal-agent-worker` only if absent. The first scheduled run will scan the configured ETA homepage and create candidates for manager review.
5. The 42 Legal Knowledge Center documents remain unverified; one scanned PDF needs OCR. No article records, OCR provider, embeddings, or semantic search are live. Do not treat these documents as verified legal authority until reviewed.
6. End-to-end Storage API checks (upload, download, signed URL expiry) have not been completed, although the 43 transferred objects remain private and SHA-256 verified.
7. Cross-tenant testing with a second real firm has not been completed. The existing SQL RLS simulations are not a substitute for a two-firm application test.
8. Auth email delivery, custom SMTP, confirmation/reset messages, and team invitations have not been verified with external recipients.
9. The Cloudflare Pages deployment is active, but a stable custom domain and Cloudflare Access policy are not yet verified. Do not share the current deployment URL with office users until Access is active.
10. Branch protection/ruleset status could not be verified through the current GitHub integration. Confirm required checks in GitHub repository settings before treating `main` as a protected release branch.

## Pilot exit criteria

The pilot is ready to receive real office data only when identity controls, tenant-isolation tests, document access tests, notification tests, hosting access restrictions, and owner acceptance tests are all complete. A green Flutter build alone is not a production-readiness sign-off.
