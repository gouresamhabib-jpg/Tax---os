# TaxOS — Audit & Assurance Module Blueprint

## Regulatory baseline

- Primary source: Egyptian Official Gazette, issue 41 bis (هـ), 15 October 2025, Prime Minister Decree 3725/2025.
- Amendment: Prime Minister Decree 1274/2026 amended the enabling clause and permits the Minister of Investment and Foreign Trade, based on the Permanent Committee's recommendation, to amend or replace the standards.
- Effective-date rule: the 2025 standards apply to audits/reviews of financial statements for financial years beginning on or after 1 January 2027. The engagement wizard must therefore evaluate the financial-period start date, not the date the auditor happens to perform the work.
- The preamble states that Egyptian standards apply to historical financial information audits, limited reviews, other assurance engagements, and related services; Quality Control Standard 1 applies across all services in scope. Professional judgment and materiality remain essential.
- Do not treat the 46-standard headline count as a universal checklist. Applicability depends on engagement type, facts, materiality, legal requirements, and the standard's own effective-date and scope provisions.

## Product architecture

### 1. Firm-wide quality management
- Quality leadership, governance and accountability.
- Ethics, independence declarations, threats/safeguards, breach reporting and annual confirmations.
- Client and engagement acceptance/continuance, integrity, conflicts, competence, capacity and resources.
- Staffing, competence, training, supervision, consultation and engagement quality review where required.
- Monitoring, file inspections, deficiencies, root-cause analysis, remediation and evidence of communication.
- Firm policies, versioning, acknowledgements and annual review.

### 2. Engagement lifecycle
1. Acceptance / continuance and conflict checks.
2. Engagement letter and agreed scope.
3. Planning, team assignment, timetable and audit strategy.
4. Understanding the entity, environment, applicable framework and internal control.
5. Risk assessment, including fraud, IT, related parties, going concern and significant risks.
6. Materiality and performance materiality.
7. Responses to assessed risks and audit programs.
8. Fieldwork and evidence capture.
9. Misstatements, consultations, review notes and communication with governance.
10. Completion procedures, subsequent events, going concern and written representations.
11. Reporting and report release.
12. File assembly, lock-down and retention.

### 3. Core electronic working-paper library
- Permanent file; current-year file; TB and lead schedules; financial-statement mapping.
- Acceptance, independence, engagement letter, planning memo and materiality.
- Entity/business understanding, walkthroughs, controls and IT environment.
- Risk matrix and audit strategy.
- Cash/banks, revenue, receivables, inventory, fixed assets, purchases/payables, expenses, payroll, debt, equity, taxes, related parties and disclosures.
- Sampling, confirmations, recalculations, analytics, estimates and journal-entry testing.
- Fraud, laws/regulations, going concern, subsequent events and litigation.
- Audit differences, passed adjustments, management representations, governance communications.
- Completion checklist, EQ review (if applicable), auditor's report and file closure.

### 4. Compliance engine
Each requirement is represented by:
- Standard code and exact paragraph reference.
- Requirement class: mandatory, conditional, objective, definition or application guidance.
- Applicability rule and engagement facts used to decide applicability.
- Linked workpaper/procedure and evidence.
- Owner, preparer, reviewer, timestamps and sign-off.
- Status: not started, in progress, complied, exception, not applicable, not reviewed.
- Rationale and exception/remediation record.

The engine must distinguish:
- Mandatory requirements from guidance and definitions.
- Conditional requirements triggered by facts.
- Not-applicable decisions, which require a documented reason.
- Standard-level applicability from individual paragraph applicability.

### 5. Engagement types
- Financial statement audit.
- Limited review.
- Other assurance.
- Agreed-upon procedures.
- Compilation / preparation and other related services.

The wizard must select the relevant standard family and must not imply that agreed-upon procedures or compilation provide an audit opinion or assurance conclusion.

### 6. AI boundaries
AI may suggest risks, anomalies, samples, journal-entry populations, missing evidence, cross-references and draft wording. AI output is always labelled as a suggestion, linked to source data, and requires auditor acceptance/rejection. AI must not determine independence, accept an engagement, close a requirement, approve a workpaper, or issue an audit opinion autonomously.

## Implementation sequence

- Phase A (this branch): secure data foundation for engagements, standards catalogue, paragraph requirements, workpapers, risks, compliance evaluations and evidence metadata.
- Phase B: seed the catalogue from the Gazette text and verify every standard title, paragraph, effective date and amendment against official sources.
- Phase C: acceptance, independence and firm-wide quality workflows.
- Phase D: planning, risk assessment, workpaper templates and audit execution.
- Phase E: completion, reporting, file lock-down, monitoring and inspection.
- Phase F: AI assistive features with human approval and audit trail.

## Release gate

Do not describe TaxOS as compliant with all Egyptian auditing standards until:
1. the full official text and amendment history have been reviewed;
2. each applicable paragraph is mapped to a procedure, workpaper or documented reason for non-applicability;
3. mandatory workflow controls and access restrictions are tested;
4. file-level audit trails and evidence retention are tested; and
5. an Egyptian licensed audit professional has reviewed the implementation and template content.
