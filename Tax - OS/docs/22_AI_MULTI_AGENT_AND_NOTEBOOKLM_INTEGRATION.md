# TaxOS Multi-Agent Research Architecture

**Document ID:** DOC-22  
**Status:** Approved architecture direction; implementation gated on Google OAuth setup  
**Last reviewed:** 21 December 2026

## 1. Decision

TaxOS will use two complementary AI capabilities:

1. **TaxOS AI Agent (primary operational agent):** document extraction, OCR, structured metadata, document classification, client/obligation linking, internal knowledge search, and workflow assistance.
2. **Google Gemini Notebook (NotebookLM) (research workspace):** a human-facing research assistant for studying Egyptian tax laws, executive regulations, official circulars, instructions, rulings, and approved precedent materials.
3. **TaxOS Knowledge Base (system of record):** the canonical store for source documents, verification status, metadata, extracted text, citations, and approved research notes.

NotebookLM is not the system of record and is not a replacement for the TaxOS AI Agent.

## 2. Current official API boundary

The official Gemini Notebook API is an Early Access Public Preview. It can create/list/get/update notebooks and add/list/get sources, including web pages, YouTube, plain text, Markdown, and uploaded files. It currently supports personal Google Accounts; Google Workspace accounts are not supported during this preview.

The documented API uses OAuth 2.0 Bearer tokens and the `https://www.googleapis.com/auth/notebook` scope. API keys are not accepted. The official documented methods cover notebook/source management; TaxOS must not assume a supported notebook question/answer endpoint exists.

References:
- https://developers.google.com/notebook/docs
- https://developers.google.com/notebook/docs/authentication
- https://developers.google.com/notebook/docs/roadmap

## 3. Separation of responsibilities

| Capability | TaxOS AI Agent | NotebookLM |
|---|---:|---:|
| OCR and extraction of scanned client documents | Yes | No |
| Classify and link documents to clients and obligations | Yes | No |
| Search the firm's structured knowledge base | Yes | Human-led research |
| Study and compare approved legal sources | Assist | Yes |
| Produce source-grounded research summaries | Assist | Yes, in its UI |
| Update TaxOS records or workflows | Yes, under authorization | No |
| Authoritative source and audit history | TaxOS | No |

NotebookLM output is advisory research. It must be reviewed by an authorized accountant before being saved as an approved TaxOS research article or used in a client filing, objection, or appeal.

## 4. Notebook organization

Create separate notebooks by stable Egyptian tax research domains, not by individual clients:

- TaxOS | ضريبة الدخل
- TaxOS | ضريبة القيمة المضافة
- TaxOS | ضريبة المرتبات
- TaxOS | الخصم والتحصيل تحت حساب الضريبة
- TaxOS | ضريبة الدمغة
- TaxOS | الفاتورة والإيصال الإلكتروني
- TaxOS | الطعون واللجان وحالات المثل
- TaxOS | الإجراءات والتعليمات الضريبية

Each source sent to a notebook should carry a stable TaxOS document identifier in its display name and source metadata where supported. The same canonical source may be published to more than one relevant notebook without duplicating the underlying TaxOS document.

## 5. Data governance and safety

- Default export scope is **verified, approved legal/research sources only**.
- Never publish client files, taxpayer IDs, financial statements, payroll, bank data, personal data, credentials, or case files containing identifiable client details to NotebookLM.
- Similar-case material may be exported only after explicit de-identification and an authorized approval step.
- Do not publish unverified imports as legal authority.
- Preserve the source URL, issuing authority, document date, legal status, verification state, TaxOS document ID, and export timestamp.
- NotebookLM summaries do not override primary legislation or official source documents.
- Google OAuth refresh tokens and client secrets must remain server-side in a protected secret store. Never place them in Flutter, browser bundles, Git, logs, or chat.
- Do not ask users to paste OAuth tokens or secrets into chat.

## 6. Integration design

The integration is a one-way publishing workflow from TaxOS to Gemini Notebook:

1. An authorized user selects an eligible verified knowledge document and a target research domain.
2. TaxOS creates a publish request in a server-side outbox with an idempotency key.
3. A privileged Edge Function validates firm membership, document verification state, export eligibility, and destination notebook mapping.
4. The function obtains a short-lived Google access token from a server-side OAuth credential flow and calls the official Gemini Notebook API.
5. TaxOS records the Google notebook/source resource names, request status, timestamps, and sanitized error details.
6. The user opens NotebookLM to research and discuss the uploaded sources.
7. An authorized user reviews the resulting research and manually saves an approved summary/citation back into TaxOS Knowledge Base.

Use an outbox with retry-safe states such as `pending`, `processing`, `published`, `retry_wait`, and `failed`. Enforce uniqueness for each TaxOS document revision + target notebook so retries do not create duplicate sources. Do not delete or overwrite canonical TaxOS documents when publishing.

## 7. Delivery phases

### Phase A — Architecture and readiness
- Record this decision and maintain TaxOS Knowledge Base as the source of truth.
- Keep client and identifiable case material excluded.
- Confirm the intended Google account is a personal Google Account for the preview.
- The Google account owner must sign in to Gemini Notebook at least once.
- Create/select a Google Cloud project, enable `notebook.googleapis.com`, configure OAuth consent, and create an OAuth client with the notebook scope.

### Phase B — Safe publishing MVP
- Add notebook destination mapping and a server-side publishing outbox.
- Add an authenticated manager action to publish eligible legal sources.
- Implement the official OAuth/API calls only after credentials are configured securely.
- Test with synthetic/public legal-source URLs and Markdown only.
- Verify source processing status and retry/idempotency behavior.

### Phase C — Research feedback loop
- Add a reviewed research-note intake workflow in TaxOS.
- Require author, reviewer, source citations, relevant tax domain, and review date.
- Keep NotebookLM chat manual until Google documents a supported API for notebook querying.
- Reassess the official API roadmap before expanding automation.

## 8. Explicit non-goals

- No browser automation, scraping of NotebookLM's private UI, unofficial cookies, or reverse-engineered endpoints.
- No automatic upload of client documents.
- No automatic acceptance of AI-generated legal conclusions.
- No claim that NotebookLM is callable as a second autonomous Q&A agent through its public API today.
- No hosted schema migration or production credential changes are authorized by this architecture document alone.

## 9. Acceptance criteria for Phase B

- Only authenticated, authorized firm members can request publication.
- Only verified and explicitly eligible knowledge documents can be published.
- Client documents and personal data are blocked by default.
- OAuth credentials and access tokens never reach the client.
- Repeated requests for the same document revision and notebook do not create duplicate sources.
- Every attempt is auditable, with sanitized errors and source resource identifiers.
- A failed Google API call does not alter or delete the canonical TaxOS source.
- Tests use synthetic or public legal materials, not real client records.
