# TaxOS — Four-Workspace Product Program (2027-01-02)

## Product direction

TaxOS is one operating system for Egyptian accounting and professional-services offices, presented as four first-class workspaces:
1. Accounting (المحاسبة)
2. Audit & Assurance (المراجعة)
3. Tax (الضرائب)
4. Company Formation & Corporate Changes (تأسيس وتعديل الشركات)

These are parallel product tracks, not a sequential roadmap where one department blocks the others. Shared services are built once and consumed by all four workspaces.

## Shared platform services

- Firm/client/company master data and multi-entity relationships.
- Contacts, authorized representatives, powers of attorney, and secure access delegation.
- Employees, roles, granular permissions, client assignment, unlimited employee seats as a product rule (subject to SaaS plan/abuse controls), activity history and audit logs.
- Tasks, approvals, reminders, calendar, notifications and SLA/deadline tracking.
- Documents, folders, metadata, versions, retention, expiry dates, e-signature expiry and secure client upload links.
- Search across client/company records, documents, workpapers, tax sources, cases and prior work, with source references.
- AI service with explicit human review/approval, provenance, prompt/output audit trail and no autonomous professional sign-off.
- Subscription/tenant boundaries, security, backups, observability and support access with time-limited authorization.

## Workspace A — Accounting (المحاسبة)

### Core workflows
- Chart of accounts with configurable templates for Egyptian entities and service/trading/industrial activities.
- General journal, recurring journals, approvals, posting/reversal and locked periods.
- General ledger, trial balance, account reconciliation and lead schedules.
- Accounts receivable/payable, customer/vendor subledgers, aging and collection/payment tracking.
- Cash and banks, multiple currencies, exchange rates, realized/unrealized FX and bank reconciliation.
- Fixed assets, additions/disposals, depreciation methods, useful lives and roll-forward schedules.
- Revenue, expenses, payroll journals, inventory/costing where applicable, taxes and related parties.
- Financial statements, comparative periods, cash flow, notes and management reports.
- Import/export Excel and controlled mapping from legacy accounting systems.
- Trial balance preparation and export for tax return and audit engagements.

### Controls
- Maker/checker approval, posting rights, period locks, immutable journal history and change logs.
- Separate tax collected/paid on behalf of government from revenue/expense when the entity is acting as agent; accounting treatment is transaction-specific.
- Multi-currency balances must retain transaction currency and functional/reporting currency amounts.

## Workspace B — Audit & Assurance (المراجعة)

### Engagement types
- Financial statement audit, limited review, other assurance, agreed-upon procedures, compilation/preparation and other related services.
- Engagement wizard determines applicable standard set from engagement type, period start, entity characteristics, public-interest status and relevant legislation.
- Never imply an audit opinion or assurance conclusion for non-assurance services.

### Full engagement lifecycle
Acceptance/continuance; independence and conflicts; competence/capacity; engagement letter; planning; entity understanding; materiality; risk assessment (fraud, IT, related parties, going concern); audit strategy; controls and substantive testing; sampling; confirmations; estimates; misstatements; governance communications; subsequent events; written representations; completion; report; file assembly and closure.

### Electronic workpaper library
Permanent/current files; trial balance; lead schedules; FS mapping; planning; materiality; risk matrix; control questionnaires; audit programs; sampling; journal testing; bank/cash; receivables; payables; revenue; expenses; inventory; fixed assets; payroll; taxes; debt; equity; related parties; confirmations; estimates; going concern; subsequent events; audit differences; management representation; completion and report.

### Quality management
Firm-wide policies and risk assessment, ethical requirements, independence, acceptance, resources, competence, consultation, supervision, engagement quality review when required, monitoring, file inspection, deficiencies, root-cause analysis and remediation.

### Standards compliance engine
Each applicable paragraph maps to its source/version, requirement class (mandatory/conditional/guidance/objective/definition), applicability decision, workpaper/procedure, evidence, owner, reviewer, status, exception and rationale. Do not seed paraphrased paragraph requirements until checked against the complete official text and amendments. Distinguish firm-wide quality management from engagement-level requirements.

### AI
Suggest anomalies, risks, journal populations, sample candidates, missing evidence, cross-references and draft wording. Human auditor must approve/reject suggestions. AI cannot decide independence, accept an engagement, approve workpapers, close requirements or issue opinions.

## Workspace C — Tax (الضرائب)

### Tax client operations
- Taxpayer profile, tax registrations, branches, tax office, legal form, activity, authorized users and delegated access.
- Tax calendar and obligation register by tax type, period, due date, status, responsible employee and reviewer.
- Prepare, review, approve and file returns with role-based permissions and filing evidence.
- Track submitted VAT and payroll tax returns and import/download filed return data when supported by an authorized official mechanism.
- Withholding tax and Form 41 preparation, reconciliation and submission tracking.
- Trial balance and ledger-to-return reconciliation, tax adjustments and supporting schedules.
- Tax assessments, notices, examinations, disputes, payments, balances, instalments, refunds and objections/appeals.
- E-invoice and e-receipt workspace with document retrieval, classification, analysis, reconciliation and exception reporting. Existing e-invoice/e-receipt source documents remain preserved and excluded from general legal research unless explicitly searched in this dedicated workspace.
- Suspicious/fictitious invoice indicators: duplicate invoice numbers, unusual patterns, counterparties, tax registration inconsistencies, amounts, timing and ledger mismatches. Output is a risk flag for human investigation, never an automated finding of fraud.
- Tax research center for legislation, executive regulations, circulars, instructions, official guides, legal articles, appeals and similar cases; passage-first search with source/reference and original document access.
- Appeal/memo assistant links every proposition to reviewed legal sources and relevant prior cases.

### Integrations and security
- ETA integration only through documented, authorized APIs or user-approved delegated mechanisms. Do not scrape protected portals or store shared user passwords as a shortcut.
- Never claim that an official API exists until verified. If no authorized integration exists, support secure user-led import/export and manual evidence capture.
- Submission status is not "filed" until official receipt/confirmation evidence is stored.

## Workspace D — Company Formation & Corporate Changes (تأسيس وتعديل الشركات)

### Company lifecycle
- Legal form selection and formation checklist.
- Name reservation, incorporation documents, capital/ownership data, partners/shareholders and beneficial ownership.
- Articles/contract drafting templates and version history.
- Manager/board appointment, powers, authorized signatories and POA tracking.
- Amendments: address, activity, capital, ownership/partners, management, articles, branch openings/closures, merger, transformation and liquidation.
- Commercial register, tax card/registration, VAT registration and licensing records.
- Government filing steps, fees, appointment/deadline tracking, submission receipts and follow-up.
- Expiry tracking for licenses, certificates, IDs/authorizations, signatures and powers.
- Document package generation, checklist validation and reviewer approval.

### Controls
- Jurisdiction and authority-specific requirements must be versioned and sourced.
- Distinguish legal advice/document preparation from official approval by the competent authority.
- Record every version, approval, submitted document and receipt.

## Cross-workspace workflows

- Accounting trial balance → audit opening balances and audit workpapers.
- Accounting ledger/invoices → tax return schedules and reconciliations.
- Tax assessments/notices → tasks, calendar, documents and appeal workspace.
- Company formation/corporate amendments → update company master data, tax registrations, authorized representatives and accounting/audit engagement records.
- A single document may be linked to multiple workspaces while retaining one canonical stored object, permissions and version history.
- Client/company dashboard displays shared tasks, deadlines, documents, risks, balances and engagement status with role-appropriate visibility.

## Product navigation

Primary navigation has exactly four prominent workspaces. Each opens its own dashboard and submenu. Shared services (clients, tasks, calendar, notifications, team, documents and global search) remain consistently available without becoming competing fifth/sixth departments. Existing working routes must be migrated, not discarded or replaced by non-functional placeholders.

## Delivery approach — parallel tracks

All four tracks proceed in parallel under one shared platform architecture:
- Track 1: Shared platform, identity, permissions, client/company records, tasks, documents and notifications.
- Track 2: Accounting ledger, trial balance, reconciliations and reporting.
- Track 3: Audit engagement/workpaper/compliance engine.
- Track 4: Tax obligations, returns, e-invoice area, research, disputes and ETA-safe integration.
- Track 5: Formation/corporate changes lifecycle and document packs.
- Track 6: Unified four-workspace navigation, dashboards, cross-links and responsive UI.

Each track ships in vertical slices (database + RLS + repository/service + UI + tests), with migration and CI gates. Shared schema contracts must be agreed before independent module migrations are merged.

## Non-negotiable release gates

- Tenant isolation/RLS tests for every tenant-owned table.
- Role/permission tests for read, create, edit, approve, file, export and support access.
- Audit logs for material changes and approvals.
- No plaintext credentials or shared ETA passwords.
- No automatic filing, professional sign-off, audit opinion or fraud conclusion by AI.
- Evidence and source provenance for tax/audit/legal conclusions.
- Backups, retention, expiry and secure file access.
- CI: formatting, static analysis, unit/integration tests, migration replay, RLS checks and web build.
- Do not claim regulatory compliance until the relevant full official texts, amendments, implementation and professional review have been verified.

## Regulatory note — audit standards

Prime Minister Decree 3725/2025 sets the new Egyptian audit/review/assurance standards for financial years beginning on or after 1 January 2027. Decree 1274/2026 amended the enabling provision to allow the Minister of Investment and Foreign Trade, based on the Permanent Committee's recommendation, to amend or replace the standards. The application engine therefore needs versioned standards and an effective-date model, not hard-coded static checklists.

Official references:
- FRA Official Gazette PDF: https://www.fra.gov.eg/wp-content/uploads/2025/10/3725-2025.pdf
- Ministry of Investment consolidated decree page: https://www.mift.gov.eg/legislation/details/291
- Decree 1274/2026 text: https://mksegypt.org/ar/decisions/34425
