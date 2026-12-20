import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "npm:@supabase/supabase-js@2.49.1";

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const MAX_BYTES = 20 * 1024 * 1024;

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
    const allowed = new Set(allowedHosts.map(normalizeHost).filter(isSafeConfiguredHost));
    if (u.protocol !== "https:" || !allowed.has(normalizeHost(u.hostname))) return null;
    if (u.username || u.password || (u.port && u.port !== "443")) return null;
    return u;
  } catch { return null; }
}
async function sha256(bytes: Uint8Array): Promise<string> {
  const digest = await crypto.subtle.digest("SHA-256", bytes);
  return [...new Uint8Array(digest)].map((b) => b.toString(16).padStart(2, "0")).join("");
}
function extFor(mime: string): string {
  return mime === "application/pdf" ? "pdf" : "html";
}

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  const headers = { ...cors, "Content-Type": "application/json" };
  try {
    if (req.method !== "POST") return new Response(JSON.stringify({ error: "POST required" }), { status: 405, headers });
    const supabaseUrl = Deno.env.get("SUPABASE_URL")!;
    const anonKey = Deno.env.get("SUPABASE_ANON_KEY")!;
    const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
    const authHeader = req.headers.get("Authorization") ?? "";
    const userClient = createClient(supabaseUrl, anonKey, { global: { headers: { Authorization: authHeader } } });
    const { data: auth, error: authError } = await userClient.auth.getUser();
    if (authError || !auth.user) return new Response(JSON.stringify({ error: "Unauthorized" }), { status: 401, headers });

    const requestBody = await req.json();
    const { firm_id, candidate_id } = requestBody;
    const taxTypeIds: string[] = Array.isArray(requestBody.tax_type_ids)
      ? [...new Set(requestBody.tax_type_ids.filter((id: unknown): id is string => typeof id === "string" && id.length > 0))]
      : (typeof requestBody.tax_type_id === "string" && requestBody.tax_type_id.length > 0 ? [requestBody.tax_type_id] : []);
    if (!firm_id || !candidate_id || taxTypeIds.length === 0) {
      return new Response(JSON.stringify({ error: "firm_id, candidate_id and at least one tax_type_id are required" }), { status: 400, headers });
    }

    const admin = createClient(supabaseUrl, serviceKey, { db: { schema: "taxos_prototype" } });
    const { data: membership } = await admin.from("firm_memberships")
      .select("id,role,status").eq("firm_id", firm_id).eq("user_id", auth.user.id).eq("status", "active").maybeSingle();
    if (!membership || !["owner", "admin", "manager"].includes(membership.role)) {
      return new Response(JSON.stringify({ error: "Only firm managers can import approved sources" }), { status: 403, headers });
    }

    const { data: candidate, error: candidateError } = await admin.from("tax_import_candidates")
      .select("id,firm_id,source_id,title,source_url,detected_document_type,status")
      .eq("firm_id", firm_id).eq("id", candidate_id).single();
    if (candidateError || !candidate) return new Response(JSON.stringify({ error: "Candidate not found" }), { status: 404, headers });
    if (candidate.status !== "pending") return new Response(JSON.stringify({ error: "Only pending candidates can be imported" }), { status: 409, headers });

    const { data: source, error: sourceError } = await admin.from("tax_import_sources")
      .select("base_url,is_active,source_name,source_category,trust_level,allowed_hosts").eq("firm_id", firm_id).eq("id", candidate.source_id).single();
    if (sourceError || !source || !source.is_active) return new Response(JSON.stringify({ error: "Registered source is unavailable" }), { status: 400, headers });
    const allowedHosts = Array.isArray(source.allowed_hosts) ? source.allowed_hosts : [];
    const sourceUrl = safeSourceUrl(candidate.source_url, allowedHosts);
    if (!sourceUrl) return new Response(JSON.stringify({ error: "Candidate URL is outside the source's explicit HTTPS host allowlist" }), { status: 400, headers });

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
      if (!response || !response.ok) {
        throw new Error("Official source returned HTTP " + (response?.status ?? "unknown"));
      }
      const contentLengthHeader = response.headers.get("content-length");
      const contentLength = contentLengthHeader ? Number(contentLengthHeader) : 0;
      if (Number.isFinite(contentLength) && contentLength > MAX_BYTES) {
        throw new Error("Document exceeds the 20 MB import limit (Content-Length: " + contentLength + " bytes)");
      }
      bytes = new Uint8Array(await response.arrayBuffer());
      if (bytes.length > MAX_BYTES) {
        throw new Error("Document exceeds the 20 MB import limit (" + bytes.length + " bytes)");
      }
      if (bytes.length > 0) break;
      lastEmptyResponse = "HTTP " + response.status +
        ", content-type=" + (response.headers.get("content-type") ?? "unknown") +
        ", content-length=" + (contentLengthHeader ?? "not provided");
    }
    if (!bytes.length) {
      throw new Error("The official source returned an empty file after retry (" + lastEmptyResponse + "). Please retry later or review the source URL.");
    }
    const finalUrl = safeSourceUrl(currentUrl.href, allowedHosts);
    if (!finalUrl) throw new Error("The source URL is outside its explicit host allowlist");

    const declaredType = (response.headers.get("content-type") ?? "").split(";")[0].trim().toLowerCase();
    const isPdf = declaredType === "application/pdf" || new TextDecoder().decode(bytes.slice(0, 5)) === "%PDF-";
    const mime = isPdf ? "application/pdf" : declaredType.includes("html") ? "text/html" : "";
    if (!mime) throw new Error("Unsupported content type: " + (declaredType || "unknown"));
    const extension = extFor(mime);
    const contentSha256 = await sha256(bytes);
    const documentId = crypto.randomUUID();
    const storagePath = firm_id + "/" + documentId + "/original." + extension;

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
      title: candidate.title,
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
    if (typeError || !validTypes || validTypes.length !== taxTypeIds.length) {
      await admin.from("tax_knowledge_documents").delete().eq("firm_id", firm_id).eq("id", documentId);
      await admin.storage.from("tax-legal-sources").remove([storagePath]);
      throw new Error("One or more selected tax categories are invalid or inactive");
    }

    const { error: linkError } = await admin.from("tax_knowledge_document_tax_types").insert(
      taxTypeIds.map((tax_type_id) => ({ firm_id, document_id: documentId, tax_type_id })),
    );
    if (linkError) {
      await admin.from("tax_knowledge_documents").delete().eq("firm_id", firm_id).eq("id", documentId);
      await admin.storage.from("tax-legal-sources").remove([storagePath]);
      throw linkError;
    }

    const { error: updateError } = await admin.from("tax_import_candidates").update({
      status: "imported", imported_document_id: documentId,
      content_sha256: contentSha256, canonical_url: finalUrl.href,
      reviewed_by_membership_id: membership.id, reviewed_at: new Date().toISOString(),
    }).eq("firm_id", firm_id).eq("id", candidate_id).eq("status", "pending");
    if (updateError) throw updateError;

    return new Response(JSON.stringify({
      success: true, document_id: documentId, storage_path: storagePath,
      mime_type: mime, extracted_characters: extractedText?.length ?? 0,
      extraction_note: extractionNote,
      requires_ocr: isPdf && !extractedText,
    }), { headers });
  } catch (error) {
    return new Response(JSON.stringify({ error: String(error) }), { status: 500, headers });
  }
});
