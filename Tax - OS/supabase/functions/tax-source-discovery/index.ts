import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "npm:@supabase/supabase-js@2.49.1";

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const jsonHeaders = { ...cors, "Content-Type": "application/json" };
const MAX_HTML_BYTES = 3 * 1024 * 1024;
const MAX_PAGES = 12;
const MAX_SCAN_BUDGET_MS = 105_000;
const MAX_FETCH_TIMEOUT_MS = 8_000;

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
    } catch { /* fall back to the legacy server key during migration */ }
  }
  return Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "";
}

async function readBodyWithLimit(response: Response, maxBytes: number): Promise<Uint8Array> {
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
        await reader.cancel("Response exceeded configured size limit");
        throw new Error(`Response exceeds the ${maxBytes} byte scan limit`);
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

function htmlText(value: string): string {
  return value.replace(/<[^>]*>/g, " ").replace(/&nbsp;/gi, " ")
    .replace(/&amp;/gi, "&").replace(/&quot;/gi, '"')
    .replace(/&#39;/gi, "'").replace(/\s+/g, " ").trim();
}
function classify(title: string, url: string): string {
  const s = (title + " " + url).toLowerCase();
  if (/تعليمات تنفيذية/.test(s)) return "executive_instruction";
  if (/كتاب دوري/.test(s)) return "periodical_book";
  if (/منشور|منشورات/.test(s)) return "circular";
  if (/لائحة تنفيذية/.test(s)) return "executive_regulation";
  if (/قرار وزاري|قرار وزير/.test(s)) return "ministerial_decree";
  if (/حكم|محكمة|قضاء|طعن/.test(s)) return "court_ruling";
  if (/قانون/.test(s)) return "law";
  if (/دليل|إرشادات|ارشادات/.test(s)) return "official_guidance";
  if (/بحث|دراسة|مجلة|كتاب/.test(s)) return "other";
  return "other";
}
function normalizeHost(value: string): string {
  return value.trim().toLowerCase().replace(/\.$/, "");
}
function isSafeConfiguredHost(host: string): boolean {
  const h = normalizeHost(host);
  if (!h || h.includes(":") || h === "localhost" || h.endsWith(".localhost") ||
      h.endsWith(".local") || h.endsWith(".internal") || h.endsWith(".test")) return false;
  if (/^\d{1,3}(\.\d{1,3}){3}$/.test(h)) return false;
  return /^[a-z0-9.-]+$/.test(h) && h.includes(".") &&
    !h.startsWith(".") && !h.endsWith(".") && !h.includes("..");
}
function allowedUrl(raw: string, base: string, allowedHosts: string[]): URL | null {
  try {
    const u = new URL(raw, base);
    const allowed = new Set(allowedHosts.map(normalizeHost).filter(isSafeConfiguredHost));
    if (u.protocol !== "https:" || !allowed.has(normalizeHost(u.hostname))) return null;
    if (u.username || u.password || (u.port && u.port !== "443")) return null;
    u.hash = "";
    return u;
  } catch { return null; }
}
async function sha256(value: string): Promise<string> {
  const bytes = new TextEncoder().encode(value);
  const digest = await crypto.subtle.digest("SHA-256", bytes);
  return [...new Uint8Array(digest)].map((b) => b.toString(16).padStart(2, "0")).join("");
}

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  let admin: ReturnType<typeof createClient> | null = null;
  let firmId: string | null = null;
  let sourceId: string | null = null;
  let scanRunId: string | null = null;
  let sourceRecord: Record<string, unknown> | null = null;
  try {
    if (req.method !== "POST") return new Response(JSON.stringify({ error: "POST required" }), { status: 405, headers: jsonHeaders });
    const supabaseUrl = Deno.env.get("SUPABASE_URL")!;
    const anon = getPublishableKey();
    if (!anon) throw new Error("Supabase publishable key is not configured.");
    const service = getServiceKey();
    const authHeader = req.headers.get("Authorization") ?? "";
    const apiKeyHeader = req.headers.get("apikey") ?? "";
    const isServiceWorker = apiKeyHeader === service || authHeader === `Bearer ${Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? ""}`;
    let userId: string | null = null;
    if (!isServiceWorker) {
      const userClient = createClient(supabaseUrl, anon, { global: { headers: { Authorization: authHeader } } });
      const { data: userData, error: userError } = await userClient.auth.getUser();
      if (userError || !userData.user) return new Response(JSON.stringify({ error: "Unauthorized" }), { status: 401, headers: jsonHeaders });
      userId = userData.user.id;
    }

    const body = await req.json();
    firmId = typeof body.firm_id === "string" ? body.firm_id : null;
    sourceId = typeof body.source_id === "string" ? body.source_id : null;
    if (!firmId || !sourceId) return new Response(JSON.stringify({ error: "firm_id and source_id are required" }), { status: 400, headers: jsonHeaders });

    const adminKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? service;
    admin = createClient(supabaseUrl, adminKey, { db: { schema: "taxos_prototype" } });
    if (!isServiceWorker) {
      const { data: membership } = await admin.from("firm_memberships")
        .select("id, role, status").eq("firm_id", firmId).eq("user_id", userId)
        .eq("status", "active").maybeSingle();
      if (!membership || !["owner", "admin", "manager"].includes(membership.role)) {
        return new Response(JSON.stringify({ error: "Only firm managers can scan registered sources" }), { status: 403, headers: jsonHeaders });
      }
    }

    const { data: source, error: sourceError } = await admin.from("tax_import_sources")
      .select("id,base_url,source_name,is_active,allowed_hosts,discovery_enabled,monitoring_enabled,source_category,trust_level,scan_interval_minutes,adapter_type,adapter_config,review_required,max_pages_per_scan,consecutive_failures")
      .eq("firm_id", firmId).eq("id", sourceId).single();
    if (sourceError || !source || !source.is_active) return new Response(JSON.stringify({ error: "Active source not found" }), { status: 404, headers: jsonHeaders });
    sourceRecord = source as unknown as Record<string, unknown>;
    if (!source.discovery_enabled) return new Response(JSON.stringify({ error: "Discovery is disabled for this source" }), { status: 409, headers: jsonHeaders });
    const adapterType = source.adapter_type ?? "html";
    if (!["html", "pdf_repository"].includes(adapterType)) return new Response(JSON.stringify({ error: "This source adapter is registered but not yet supported by the current scanner.", adapter_type: adapterType }), { status: 409, headers: jsonHeaders });
    const maxPages = Math.max(1, Math.min(MAX_PAGES, Number(source.max_pages_per_scan ?? MAX_PAGES)));
    const scanDeadline = Date.now() + MAX_SCAN_BUDGET_MS;

    const allowedHosts = Array.isArray(source.allowed_hosts) ? source.allowed_hosts : [];
    const root = allowedUrl(source.base_url, source.base_url, allowedHosts);
    if (!root) return new Response(JSON.stringify({
      error: "Source URL is not in its explicit HTTPS host allowlist. Add the exact hostname to allowed_hosts first.",
      configured_hosts: allowedHosts,
    }), { status: 400, headers: jsonHeaders });

    const { data: scanRun, error: runError } = await admin.from("tax_source_scan_runs")
      .insert({ firm_id: firmId, source_id: sourceId, job_id: typeof body.agent_job_id === "string" ? body.agent_job_id : null, status: "running" })
      .select("id").single();
    if (runError || !scanRun) throw new Error("Could not create source scan run: " + (runError?.message ?? "unknown"));
    scanRunId = scanRun.id;

    const pageUrls = new Map<string, string>([[root.href, source.source_name]]);
    const fetchHtml = async (inputUrl: string): Promise<{ html: string; etag: string | null; lastModified: string | null }> => {
      let current = allowedUrl(inputUrl, root.href, allowedHosts);
      if (!current) throw new Error("Page URL is outside the source host allowlist");
      let response: Response | null = null;
      for (let hop = 0; hop <= 4; hop++) {
        const remainingMs = scanDeadline - Date.now();
        if (remainingMs <= 0) throw new Error("Source scan time budget exhausted");
        response = await fetch(current.href, {
          redirect: "manual",
          headers: { "User-Agent": "TaxOS Legal Source Monitor/2.0", "Accept": "text/html,application/xhtml+xml" },
          signal: AbortSignal.timeout(Math.max(1, Math.min(MAX_FETCH_TIMEOUT_MS, remainingMs))),
        });
        if (response.status >= 300 && response.status < 400) {
          const location = response.headers.get("location");
          if (!location || hop === 4) throw new Error("Invalid or excessive redirect from registered source");
          const next = allowedUrl(location, current.href, allowedHosts);
          if (!next) throw new Error("Source redirected outside its explicit host allowlist");
          current = next;
          continue;
        }
        break;
      }
      if (!response || !response.ok) throw new Error("HTTP " + (response?.status ?? "unknown") + " for " + inputUrl);
      const type = response.headers.get("content-type") ?? "";
      if (!type.includes("text/html") && !type.includes("application/xhtml")) {
        return { html: "", etag: response.headers.get("etag"), lastModified: response.headers.get("last-modified") };
      }
      const declaredLength = Number(response.headers.get("content-length") ?? "0");
      if (declaredLength > MAX_HTML_BYTES) throw new Error("HTML page exceeds the 3 MB scan limit");
      const bytes = await readBodyWithLimit(response, MAX_HTML_BYTES);
      return {
        html: new TextDecoder("utf-8").decode(bytes),
        etag: response.headers.get("etag"),
        lastModified: response.headers.get("last-modified"),
      };
    };

    const rootResponse = await fetchHtml(root.href);
    const rootHtml = rootResponse.html;
    const linkPattern = /<a\b[^>]*href\s*=\s*["']([^"'#]+)["'][^>]*>([\s\S]*?)<\/a>/gi;
    let match: RegExpExecArray | null;
    while ((match = linkPattern.exec(rootHtml)) !== null) {
      const u = allowedUrl(match[1], root.href, allowedHosts);
      const title = htmlText(match[2]);
      if (!u || !title) continue;
      const isPdf = /\.pdf($|\?)/i.test(u.pathname + u.search);
      const relevant = /(قانون|قرار|تعليمات|منشور|كتاب دوري|دليل|لائحة|ضريب|ضريبية|تشريع|مذكرة|إرشادات|ارشادات|حكم|محكمة|بحث|دراسة)/i.test(title + " " + u.pathname);
      if (isPdf || relevant) pageUrls.set(u.href, title);
    }

    const candidates = new Map<string, { title: string; page: string; type: string; mime: string }>();
    const pages = [...pageUrls.entries()].slice(0, maxPages);
    let budgetExhausted = false;
    for (const [pageUrl, pageTitle] of pages) {
      if (Date.now() >= scanDeadline) {
        budgetExhausted = true;
        break;
      }
      if (/\.pdf($|\?)/i.test(new URL(pageUrl).pathname + new URL(pageUrl).search)) {
        candidates.set(pageUrl, { title: pageTitle, page: root.href, type: classify(pageTitle, pageUrl), mime: "application/pdf" });
        continue;
      }
      try {
        const response = pageUrl === root.href ? rootResponse : await fetchHtml(pageUrl);
        linkPattern.lastIndex = 0;
        while ((match = linkPattern.exec(response.html)) !== null) {
          const u = allowedUrl(match[1], pageUrl, allowedHosts);
          const title = htmlText(match[2]);
          if (!u || !title) continue;
          const pdf = /\.pdf($|\?)/i.test(u.pathname + u.search);
          const relevant = /(قانون|قرار|تعليمات|منشور|كتاب دوري|دليل|لائحة|ضريب|تشريع|إرشادات|ارشادات|حكم|محكمة|بحث|دراسة)/i.test(title + " " + u.pathname);
          if (pdf || relevant) {
            candidates.set(u.href, { title, page: pageUrl, type: classify(title, u.href), mime: pdf ? "application/pdf" : "text/html" });
          }
        }
      } catch {
        // Continue scanning other pages if one subpage is unavailable.
      }
    }

    let inserted = 0;
    let duplicates = 0;
    for (const [candidateUrl, item] of candidates) {
      const { data: added, error } = await admin.from("tax_import_candidates").upsert({
        firm_id: firmId,
        source_id: sourceId,
        title: item.title,
        source_url: candidateUrl,
        canonical_url: candidateUrl,
        discovered_from_url: item.page,
        detected_document_type: item.type,
        content_type: item.mime,
        discovery_metadata: {
          source_category: source.source_category,
          trust_level: source.trust_level,
          discovery_agent_version: "2.1",
          adapter_type: adapterType,
          review_required: source.review_required !== false,
        },
      }, { onConflict: "firm_id,source_url", ignoreDuplicates: true }).select("id");
      if (error) throw new Error("Candidate upsert failed: " + error.message);
      if (added?.length) inserted += added.length;
      else duplicates++;
    }

    const now = new Date();
    const nextScan = new Date(now.getTime() + Math.max(15, source.scan_interval_minutes ?? 360) * 60_000);
    const rootHash = await sha256(rootHtml);
    const { error: updateSourceError } = await admin.from("tax_import_sources").update({
      last_scanned_at: now.toISOString(),
      last_successful_scan_at: now.toISOString(),
      last_scan_status: budgetExhausted ? "partial" : "success",
      consecutive_failures: 0,
      disabled_until: null,
      last_scan_error: null,
      last_etag: rootResponse.etag,
      last_modified_header: rootResponse.lastModified,
      last_content_sha256: rootHash,
      next_scan_at: nextScan.toISOString(),
      updated_at: now.toISOString(),
    }).eq("firm_id", firmId).eq("id", sourceId);
    if (updateSourceError) throw updateSourceError;

    await admin.from("tax_source_scan_runs").update({
      status: budgetExhausted ? "partial" : "succeeded",
      completed_at: now.toISOString(),
      pages_checked: pages.length,
      candidates_found: candidates.size,
      candidates_new: inserted,
      candidates_duplicate: duplicates,
      scan_metadata: { source_category: source.source_category, trust_level: source.trust_level, adapter_type: adapterType, review_required: source.review_required !== false, root_sha256: rootHash },
    }).eq("firm_id", firmId).eq("id", scanRunId);

    return new Response(JSON.stringify({
      success: true,
      source_category: source.source_category,
      trust_level: source.trust_level,
      scanned_pages: pages.length,
      discovered: candidates.size,
      inserted,
      duplicates,
      next_scan_at: nextScan.toISOString(),
      partial: budgetExhausted,
    }), { headers: jsonHeaders });
  } catch (error) {
    const message = error instanceof Error ? error.message : String(error);
    if (admin && firmId && sourceId) {
      const now = new Date().toISOString();
      if (scanRunId) {
        await admin.from("tax_source_scan_runs").update({
          status: "failed", completed_at: now, error_message: message,
          error_code: "SOURCE_SCAN_FAILED",
        }).eq("firm_id", firmId).eq("id", scanRunId);
      }
      const failures = Number(sourceRecord?.consecutive_failures ?? 0) + 1;
      const retryMinutes = Math.min(1440, Math.max(15, Number(sourceRecord?.scan_interval_minutes ?? 360)) * (2 ** Math.min(failures, 4)));
      const nextScanAt = new Date(Date.now() + retryMinutes * 60_000).toISOString();
      const disabledUntil = failures >= 5
        ? new Date(Date.now() + 24 * 60 * 60_000).toISOString()
        : null;
      await admin.from("tax_import_sources").update({
        last_scanned_at: now,
        last_scan_status: "failed",
        consecutive_failures: failures,
        last_scan_error: message.slice(0, 2000),
        next_scan_at: nextScanAt,
        disabled_until: disabledUntil,
        updated_at: now,
      }).eq("firm_id", firmId).eq("id", sourceId);
    }
    return new Response(JSON.stringify({ error: message }), { status: 500, headers: jsonHeaders });
  }
});