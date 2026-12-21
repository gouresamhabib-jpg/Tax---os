import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "npm:@supabase/supabase-js@2.49.1";

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const MAX_BYTES = 20 * 1024 * 1024;

async function readBodyWithLimit(response: Response, maxBytes: number): Promise<Uint8Array<ArrayBuffer>> {
  if (!response.body) return new Uint8Array();
  const reader = response.body.getReader();
  const chunks: Uint8Array[] = [];
  let total = 0;
  try {
    while (true) {
      const { done, value } = await reader.read();
      if (done) break;
      total += value.byteLength;
      if (total > maxBytes) {
        await reader.cancel("Document exceeded configured import limit");
        throw new Error(`Document exceeds the ${Math.floor(maxBytes / (1024 * 1024))} MB import limit`);
      }
      chunks.push(value);
    }
  } finally {
    reader.releaseLock();
  }
  const result = new Uint8Array(total);
  let offset = 0;
  for (const chunk of chunks) {
    result.set(chunk, offset);
    offset += chunk.byteLength;
  }
  return result;
}

function cleanHtml(input: string): string {
  return input
    .replace(/<script\b[^>]*>[\s\S]*?<\/script>/gi, " ")
    .replace(/<style\b[^>]*>[\s\S]*?<\/style>/gi, " ")
    .replace(/<noscript\b[^>]*>[\s\S]*?<\/noscript>/gi, " ")
    .replace(/<br\s*\/?>/gi, "\n")
    .replace(/<\/(p|div|li|h[1-6]|tr)>/gi, "\n")
    .replace(/<[^>]+>/g, " ")
    .replace(/&nbsp;/gi, " ").replace(/&amp;/gi, "&")
    .replace(/&quot;/gi, '"').replace(/&#39;/gi, "'")
    .replace(/&lt;/gi, "<").replace(/&gt;/gi, ">")
    .replace(/[ \t]+/g, " ").replace(/\n\s*\n+/g, "\n\n")
    .trim();
}
function normalizeHost(hostname: string): string {
  return hostname.trim().toLowerCase().replace(/\.$/, "");
}
function isSafeConfiguredHost(host: string): boolean {
  const h = normalizeHost(host);
  if (!h || h.includes(":") || h === "localhost" || h.endsWith(".localhost") ||
      h.endsWith(".local") || h.endsWith(".internal") || h.endsWith(".test")) return false;
  if (/^\d{1,3}(\.\d{1,3}){3}$/.test(h)) return false;
  return /^[a-z0-9.-]+$/.test(h) && h.includes(".") &&
    !h.startsWith(".") && !h.endsWith(".") && !h.includes("..");
}
function safeSourceUrl(value: string, allowedHosts: string[]): URL | null {
  try {
    const u = new URL(value);
    const configuredHosts = allowedHosts.map(normalizeHost).filter(isSafeConfiguredHost);
    const allowed = new Set<string>();
    for (const host of configuredHosts) {
      allowed.add(host);
      // Government portals sometimes publish links on the apex host while the
      // registered source is configured with its www alias (or vice versa).
      // Permit only this exact www/apex pair, never arbitrary sibling subdomains.
      if (host.startsWith("www.")) allowed.add(host.slice(4));
      else allowed.add("www." + host);
    }
    if (u.protocol !== "https:" || !allowed.has(normalizeHost(u.hostname))) return null;
    if (u.username || u.password || (u.port && u.port !== "443")) return null;
    return u;
  } catch { return null; }
}
async function sha256(bytes: Uint8Array): Promise<string> {
  const buffer = new ArrayBuffer(bytes.byteLength);
  new Uint8Array(buffer).set(bytes);
  const digest = await crypto.subtle.digest("SHA-256", buffer);
  return [...new Uint8Array(digest)].map((b) => b.toString(16).padStart(2, "0")).join("");
}

function htmlDecode(value: string): string {
  return value.replace(/&nbsp;/gi, " ").replace(/&amp;/gi, "&")
    .replace(/&quot;/gi, '"').replace(/&#39;/gi, "'")
    .replace(/&lt;/gi, "<").replace(/&gt;/gi, ">");
}
function findDocumentLinks(html: string, pageUrl: URL, allowedHosts: string[]): Array<{title:string;url:string}> {
  const found = new Map<string, {title:string;url:string}>();
  const pattern = /<a\b([^>]*?)href\s*=\s*["']([^"'#]+)["']([^>]*)>([\s\S]*?)<\/a>/gi;
  let match: RegExpExecArray | null;
  while ((match = pattern.exec(html)) !== null && found.size < 30) {
    let target: URL | null = null;
    try { target = safeSourceUrl(new URL(htmlDecode(match[2].trim()), pageUrl).href, allowedHosts); } catch { continue; }
    if (!target) continue;
    const label = htmlDecode(match[4].replace(/<[^>]+>/g, " ").replace(/\s+/g, " ").trim());
    const context = (match[1] + " " + match[3]).replace(/<[^>]+>/g, " ");
    const isPdf = /\.pdf($|[?#])/i.test(target.pathname + target.search);
    const looksLikeDownload = /(download|attachment|document|file|publication|gazette|legislation|viewfile|\.pdf)/i.test(target.href + " " + label + " " + context);
    if (!isPdf && !looksLikeDownload) continue;
    if (target.href === pageUrl.href) continue;
    found.set(target.href, { title: label || target.pathname.split("/").pop() || "Official document", url: target.href });
  }
  return [...found.values()];
}

function extFor(mime: string): string {
  return mime === "application/pdf" ? "pdf" : "html";
}

function getPublishableKey(): string {
  const raw = Deno.env.get("SUPABASE_PUBLISHABLE_KEYS");
  if (raw) {
    try {
      const parsed = JSON.parse(raw);
      if (typeof parsed.default === "string" && parsed.default.length > 0) return parsed.default;
    } catch { /* fall back to the legacy anon key */ }
  }
  return Deno.env.get("SUPABASE_ANON_KEY") ?? "";
}

function getServiceKey(): string {
  const raw = Deno.env.get("SUPABASE_SECRET_KEYS");
  if (raw) {
    try {
      const parsed = JSON.parse(raw);
      if (typeof parsed.default === "string" && parsed.default.length > 0) return parsed.default;
    } catch { /* fall back to the legacy service role key */ }
  }
  return Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "";
}

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  const headers = { ...cors, "Content-Type": "application/json" };
  let admin: any = null;
  let firmId: string | null = null;
  let candidateId: string | null = null;
  let processingToken: string | null = null;
  let createdDocumentId: string | null = null;
  let uploadedStoragePath: string | null = null;
  try {
    if (req.method !== "POST") return new Response(JSON.stringify({ error: "POST required" }), { status: 405, headers });
    const supabaseUrl = Deno.env.get("SUPABASE_URL")!;
    const anonKey = getPublishableKey();
    if (!anonKey) throw new Error("Supabase publishable key is not configured.");
    const serviceKey = getServiceKey();
    if (!serviceKey) throw new Error("Supabase server key is not configured.");
    const authHeader = req.headers.get("Authorization") ?? "";
    const userClient = createClient<any>(supabaseUrl, anonKey, { global: { headers: { Authorization: authHeader } } });
    const { data: auth, error: authError } = await userClient.auth.getUser();
    if (authError || !auth.user) return new Response(JSON.stringify({ error: "Unauthorized" }), { status: 401, headers });

    const requestBody = await req.json();
    const selectedDocumentUrl = typeof requestBody.selected_document_url === "string" ? requestBody.selected_document_url : null;
    const selectedDocumentTitle = typeof requestBody.selected_document_title === "string" ? requestBody.selected_document_title.trim() : "";
    firmId = typeof requestBody.firm_id === "string" ? requestBody.firm_id : null;
    candidateId = typeof requestBody.candidate_id === "string" ? requestBody.candidate_id : null;
    const firm_id = firmId;
    const candidate_id = candidateId;
    const taxTypeIds: string[] = Array.isArray(requestBody.tax_type_ids)
      ? [...new Set(requestBody.tax_type_ids.filter((id: unknown): id is string => typeof id === "string" && id.length > 0))]
      : (typeof requestBody.tax_type_id === "string" && requestBody.tax_type_id.length > 0 ? [requestBody.tax_type_id] : []);
    const domainIds: string[] = [];
    if (Array.isArray(requestBody.domain_ids)) {
      for (const rawDomainId of requestBody.domain_ids as unknown[]) {
        if (typeof rawDomainId === "string" && rawDomainId.length > 0 && !domainIds.includes(rawDomainId)) {
          domainIds.push(rawDomainId);
        }
      }
    }
    if (!firm_id || !candidate_id || taxTypeIds.length === 0) {
      return new Response(JSON.stringify({ error: "firm_id, candidate_id and at least one tax_type_id are required" }), { status: 400, headers });
    }

    admin = createClient<any>(supabaseUrl, serviceKey, { db: { schema: "taxos_prototype" } } as any);
    const { data: membership } = await admin.from("firm_memberships")
      .select("id,role,status").eq("firm_id", firm_id).eq("user_id", auth.user.id).eq("status", "active").maybeSingle();
    if (!membership || !["owner", "admin", "manager"].includes(membership.role)) {
      return new Response(JSON.stringify({ error: "Only firm managers can import approved sources" }), { status: 403, headers });
    }

    // Release imports abandoned by a crashed function. The token prevents an
    // older invocation from completing after a newer invocation has claimed it.
    const staleBefore = new Date(Date.now() - 30 * 60_000).toISOString();
    const { error: staleReleaseError } = await admin.from("tax_import_candidates").update({
      status: "pending",
      processing_started_at: null,
      processing_token: null,
      last_processing_error: "Previous import lease expired; safe to retry.",
    }).eq("firm_id", firm_id).eq("status", "importing").lt("processing_started_at", staleBefore);
    if (staleReleaseError) throw staleReleaseError;

    const { data: candidate, error: candidateError } = await admin.from("tax_import_candidates")
      .select("id,firm_id,source_id,title,source_url,detected_document_type,status")
      .eq("firm_id", firm_id).eq("id", candidate_id).single();
    if (candidateError || !candidate) return new Response(JSON.stringify({ error: "Candidate not found" }), { status: 404, headers });
    if (candidate.status !== "pending") return new Response(JSON.stringify({ error: "Only pending candidates can be imported" }), { status: 409, headers });

    const { data: source, error: sourceError } = await admin.from("tax_import_sources")
      .select("base_url,is_active,source_name,source_category,trust_level,allowed_hosts").eq("firm_id", firm_id).eq("id", candidate.source_id).single();
    if (sourceError || !source || !source.is_active) return new Response(JSON.stringify({ error: "Registered source is unavailable" }), { status: 400, headers });
    const allowedHosts = Array.isArray(source.allowed_hosts) ? source.allowed_hosts : [];
    const sourceUrl = safeSourceUrl(selectedDocumentUrl ?? candidate.source_url, allowedHosts);
    if (!sourceUrl) return new Response(JSON.stringify({ error: "Candidate/document URL is outside the source's explicit HTTPS host allowlist" }), { status: 400, headers });

    processingToken = crypto.randomUUID();
    const { data: claimedCandidate, error: claimError } = await admin.from("tax_import_candidates")
      .update({
        status: "importing",
        processing_started_at: new Date().toISOString(),
        processing_token: processingToken,
        last_processing_error: null,
      })
      .eq("firm_id", firm_id)
      .eq("id", candidate_id)
      .eq("status", "pending")
      .select("id")
      .maybeSingle();
    if (claimError) throw claimError;
    if (!claimedCandidate) {
      return new Response(JSON.stringify({ error: "This candidate is already being imported or has already been reviewed." }), { status: 409, headers });
    }

    let currentUrl = sourceUrl;
    let response: Response | null = null;
    let bytes = new Uint8Array();
    let lastEmptyResponse = "";
    // Some government-hosted files intermittently return an empty 200 response to
    // non-browser clients. Retry once with browser-like request headers.
    for (let attempt = 0; attempt < 2; attempt++) {
      currentUrl = sourceUrl;
      for (let hop = 0; hop <= 4; hop++) {
        response = await fetch(currentUrl.href, {
          redirect: "manual",
          headers: attempt === 0
            ? { "User-Agent": "TaxOS Official Legal Source Importer/1.0", "Accept": "application/pdf,text/html,application/xhtml+xml" }
            : {
              "User-Agent": "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 Chrome/120.0.0.0 Safari/537.36",
              "Accept": "application/pdf,application/xhtml+xml,text/html;q=0.9,*/*;q=0.8",
              "Accept-Language": "ar-EG,ar;q=0.9,en;q=0.8",
              "Referer": source.base_url,
            },
          signal: AbortSignal.timeout(25000),
        });
        if (response.status >= 300 && response.status < 400) {
          const location = response.headers.get("location");
          if (!location || hop === 4) throw new Error("Invalid or excessive redirect from official source");
          const nextUrl = safeSourceUrl(new URL(location, currentUrl).href, allowedHosts);
          if (!nextUrl) throw new Error("The source redirected outside its explicit host allowlist");
          currentUrl = nextUrl;
          continue;
        }
        break;
      }
      const finalResponse = response;
      if (!finalResponse || !finalResponse.ok) {
        throw new Error("Official source returned HTTP " + (finalResponse?.status ?? "unknown"));
      }
      const contentLengthHeader = finalResponse.headers.get("content-length");
      const contentLength = contentLengthHeader ? Number(contentLengthHeader) : 0;
      if (Number.isFinite(contentLength) && contentLength > MAX_BYTES) {
        throw new Error("Document exceeds the 20 MB import limit (Content-Length: " + contentLength + " bytes)");
      }
      bytes = await readBodyWithLimit(finalResponse, MAX_BYTES);
      if (bytes.length > 0) break;
      lastEmptyResponse = "HTTP " + finalResponse.status +
        ", content-type=" + (finalResponse.headers.get("content-type") ?? "unknown") +
        ", content-length=" + (contentLengthHeader ?? "not provided");
    }
    if (!bytes.length) {
      throw new Error("The official source returned an empty file after retry (" + lastEmptyResponse + "). Please retry later or review the source URL.");
    }
    const finalUrl = safeSourceUrl(currentUrl.href, allowedHosts);
    if (!finalUrl) throw new Error("The source URL is outside its explicit host allowlist");

    const declaredType = (response?.headers.get("content-type") ?? "").split(";")[0].trim().toLowerCase();
    const isPdf = declaredType === "application/pdf" || new TextDecoder().decode(bytes.slice(0, 5)) === "%PDF-";
    const mime = isPdf ? "application/pdf" : declaredType.includes("html") ? "text/html" : "";
    if (!mime) throw new Error("Unsupported content type: " + (declaredType || "unknown"));

    // A discovered URL may be a landing page listing separate laws/PDFs.
    // Ask the reviewer to select the actual instrument instead of archiving the directory page.
    if (mime === "text/html" && !selectedDocumentUrl) {
      const html = new TextDecoder("utf-8").decode(bytes);
      const links = findDocumentLinks(html, finalUrl, allowedHosts);
      if (links.length > 0) {
        const { error: releaseError } = await admin.from("tax_import_candidates").update({
          status: "pending", processing_started_at: null, processing_token: null,
          last_processing_error: null,
        }).eq("firm_id", firm_id).eq("id", candidate_id)
          .eq("status", "importing").eq("processing_token", processingToken);
        if (releaseError) throw releaseError;
        processingToken = null;
        return new Response(JSON.stringify({
          success: false, requires_document_selection: true,
          landing_page_url: finalUrl.href, documents: links,
          message: "This page contains separate official documents. Select the document to import.",
        }), { headers });
      }
    }
    const extension = extFor(mime);
    const contentSha256 = await sha256(bytes);
    const documentId = crypto.randomUUID();
    createdDocumentId = documentId;
    const storagePath = firm_id + "/" + documentId + "/original." + extension;
    uploadedStoragePath = storagePath;

    let extractedText: string | null = null;
    let extractionNote: string | null = null;
    if (isPdf) {
      // Do not parse PDFs inside this request: large/complex official PDFs can
      // exceed the Edge Function CPU budget and prevent the source file itself
      // from being stored. Keep the original PDF and defer text extraction/OCR.
      extractedText = null;
      extractionNote = "تم حفظ ملف PDF الأصلي. لم يتم استخراج النص تلقائيًا لتجنب انتهاء مهلة المعالجة؛ يلزم استخراج النص أو OCR في خطوة منفصلة.";
    } else {
      extractedText = cleanHtml(new TextDecoder("utf-8").decode(bytes)) || null;
      if (!extractedText) extractionNote = "The HTML page did not yield readable text.";
    }

    const { error: uploadError } = await admin.storage.from("tax-legal-sources").upload(storagePath, bytes, {
      contentType: mime, upsert: false, cacheControl: "3600",
    });
    if (uploadError) throw uploadError;

    const { error: docError } = await admin.from("tax_knowledge_documents").insert({
      id: documentId,
      firm_id,
      document_type: candidate.detected_document_type,
      title: selectedDocumentTitle || candidate.title,
      issuing_authority: source.source_name,
      source_url: finalUrl.href,
      storage_path: storagePath,
      extracted_text: extractedText,
      summary: extractionNote,
      legal_status: "unknown",
      verification_status: "unverified",
      created_by_membership_id: membership.id,
    });
    if (docError) {
      await admin.storage.from("tax-legal-sources").remove([storagePath]);
      throw docError;
    }

    const { data: validTypes, error: typeError } = await admin.from("tax_knowledge_tax_types")
      .select("id").eq("firm_id", firm_id).eq("is_active", true).in("id", taxTypeIds);
    const { data: validDomains, error: domainError } = domainIds.length
      ? await admin.from("tax_knowledge_domains").select("id,parent_id").eq("firm_id", firm_id).eq("is_active", true).in("id", domainIds)
      : { data: [], error: null };
    if (typeError || !validTypes || validTypes.length !== taxTypeIds.length ||
        domainError || !validDomains || validDomains.length !== domainIds.length) {
      await admin.from("tax_knowledge_documents").delete().eq("firm_id", firm_id).eq("id", documentId);
      await admin.storage.from("tax-legal-sources").remove([storagePath]);
      throw new Error("One or more selected tax categories or research domains are invalid or inactive");
    }

    const { error: linkError } = await admin.from("tax_knowledge_document_tax_types").insert(
      taxTypeIds.map((tax_type_id) => ({ firm_id, document_id: documentId, tax_type_id })),
    );
    if (linkError) {
      await admin.from("tax_knowledge_documents").delete().eq("firm_id", firm_id).eq("id", documentId);
      await admin.storage.from("tax-legal-sources").remove([storagePath]);
      throw linkError;
    }

    if (domainIds.length) {
      // A child topic is also linked to its parent so both the topic filter
      // and the top-level research-domain filter include the imported record.
      const persistedDomainIds = [...new Set([
        ...domainIds,
        ...(validDomains as Array<{ parent_id?: string | null }>)
          .map((domain) => domain.parent_id)
          .filter((id: string | null | undefined): id is string => typeof id === "string" && id.length > 0),
      ])];
      const { error: domainLinkError } = await admin.from("tax_knowledge_document_domains").insert(
        persistedDomainIds.map((domain_id) => ({ firm_id, document_id: documentId, domain_id })),
      );
      if (domainLinkError) {
        await admin.from("tax_knowledge_documents").delete().eq("firm_id", firm_id).eq("id", documentId);
        await admin.storage.from("tax-legal-sources").remove([storagePath]);
        throw domainLinkError;
      }
    }

    const { data: completedCandidate, error: updateError } = await admin.from("tax_import_candidates").update({
      status: "imported", imported_document_id: documentId,
      content_sha256: contentSha256, canonical_url: finalUrl.href,
      reviewed_by_membership_id: membership.id, reviewed_at: new Date().toISOString(),
      processing_started_at: null, processing_token: null, last_processing_error: null,
    }).eq("firm_id", firm_id).eq("id", candidate_id)
      .eq("status", "importing").eq("processing_token", processingToken)
      .select("id").maybeSingle();
    if (updateError) throw updateError;
    if (!completedCandidate) throw new Error("Import claim expired before the candidate could be finalized.");

    return new Response(JSON.stringify({
      success: true, document_id: documentId, storage_path: storagePath,
      mime_type: mime, extracted_characters: extractedText?.length ?? 0,
      extraction_note: extractionNote,
      requires_ocr: isPdf && !extractedText,
    }), { headers });
  } catch (error) {
    const message = error instanceof Error ? error.message : String(error);
    if (admin && firmId && candidateId && processingToken) {
      await admin.from("tax_import_candidates").update({
        status: "pending",
        processing_started_at: null,
        processing_token: null,
        last_processing_error: message.slice(0, 2000),
      }).eq("firm_id", firmId).eq("id", candidateId)
        .eq("status", "importing").eq("processing_token", processingToken);
    }
    if (admin && firmId && createdDocumentId) {
      await admin.from("tax_knowledge_documents").delete()
        .eq("firm_id", firmId).eq("id", createdDocumentId);
    }
    if (admin && uploadedStoragePath) {
      await admin.storage.from("tax-legal-sources").remove([uploadedStoragePath]);
    }
    return new Response(JSON.stringify({ error: message }), { status: 500, headers });
  }
});
