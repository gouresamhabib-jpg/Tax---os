import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "npm:@supabase/supabase-js@2.49.1";

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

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
  if (/قانون/.test(s)) return "law";
  if (/دليل|إرشادات|ارشادات/.test(s)) return "official_guidance";
  return "other";
}
function allowedUrl(raw: string, base: string, allowedHost: string): URL | null {
  try {
    const u = new URL(raw, base);
    if (u.protocol !== "https:" || u.hostname !== allowedHost) return null;
    if (u.username || u.password || u.hostname === "localhost" || /^\\d+(\\.\\d+){3}$/.test(u.hostname)) return null;
    u.hash = "";
    return u;
  } catch { return null; }
}

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  try {
    if (req.method !== "POST") return new Response(JSON.stringify({ error: "POST required" }), { status: 405, headers: { ...cors, "Content-Type": "application/json" } });
    const url = Deno.env.get("SUPABASE_URL")!;
    const anon = Deno.env.get("SUPABASE_ANON_KEY")!;
    const service = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
    const authHeader = req.headers.get("Authorization") ?? "";
    const userClient = createClient(url, anon, { global: { headers: { Authorization: authHeader } } });
    const { data: userData, error: userError } = await userClient.auth.getUser();
    if (userError || !userData.user) return new Response(JSON.stringify({ error: "Unauthorized" }), { status: 401, headers: { ...cors, "Content-Type": "application/json" } });

    const { firm_id, source_id } = await req.json();
    if (!firm_id || !source_id) return new Response(JSON.stringify({ error: "firm_id and source_id are required" }), { status: 400, headers: { ...cors, "Content-Type": "application/json" } });
    const admin = createClient(url, service, { db: { schema: "taxos_prototype" } });
    const { data: membership } = await admin.from("firm_memberships").select("id, role, status").eq("firm_id", firm_id).eq("user_id", userData.user.id).eq("status", "active").maybeSingle();
    if (!membership || !["owner", "admin", "manager"].includes(membership.role)) return new Response(JSON.stringify({ error: "Insufficient permissions to scan official sources" }), { status: 403, headers: { ...cors, "Content-Type": "application/json" } });

    const { data: source, error: sourceError } = await admin.from("tax_import_sources").select("id, base_url, source_name, is_active").eq("firm_id", firm_id).eq("id", source_id).single();
    if (sourceError || !source || !source.is_active) return new Response(JSON.stringify({ error: "Active source not found" }), { status: 404, headers: { ...cors, "Content-Type": "application/json" } });

    const root = allowedUrl(source.base_url, source.base_url, new URL(source.base_url).hostname);
    if (!root) return new Response(JSON.stringify({ error: "Source URL is not allowlisted" }), { status: 400, headers: { ...cors, "Content-Type": "application/json" } });
    const pageUrls = new Map<string, string>([[root.href, source.source_name]]);
    const fetchHtml = async (u: string) => {
      let current = allowedUrl(u, root.href, root.hostname);
      if (!current) throw new Error("Page URL is outside the approved official domain");
      let response: Response | null = null;
      for (let hop = 0; hop <= 4; hop++) {
        response = await fetch(current.href, {
          redirect: "manual",
          headers: { "User-Agent": "TaxOS Official Source Monitor/1.0", "Accept": "text/html,application/xhtml+xml" },
          signal: AbortSignal.timeout(12000),
        });
        if (response.status >= 300 && response.status < 400) {
          const location = response.headers.get("location");
          if (!location || hop === 4) throw new Error("Invalid or excessive redirect from official source");
          const next = allowedUrl(location, current.href, root.hostname);
          if (!next) throw new Error("Official source redirected outside the approved ETA domain");
          current = next;
          continue;
        }
        break;
      }
      if (!response || !response.ok) throw new Error("HTTP " + (response?.status ?? "unknown") + " for " + u);
      const type = response.headers.get("content-type") ?? "";
      if (!type.includes("text/html") && !type.includes("application/xhtml")) return "";
      const declaredLength = Number(response.headers.get("content-length") ?? "0");
      if (declaredLength > 3 * 1024 * 1024) throw new Error("HTML page exceeds the 3 MB scan limit");
      const bytes = new Uint8Array(await response.arrayBuffer());
      if (bytes.byteLength > 3 * 1024 * 1024) throw new Error("HTML page exceeds the 3 MB scan limit");
      return new TextDecoder("utf-8").decode(bytes);
    };
    const rootHtml = await fetchHtml(root.href);
    const linkPattern = /<a\b[^>]*href\s*=\s*["']([^"'#]+)["'][^>]*>([\s\S]*?)<\/a>/gi;
    let match: RegExpExecArray | null;
    while ((match = linkPattern.exec(rootHtml)) !== null) {
      const u = allowedUrl(match[1], root.href, root.hostname);
      const title = htmlText(match[2]);
      if (!u || !title) continue;
      const isPdf = /\.pdf($|\?)/i.test(u.pathname + u.search);
      const relevant = /(قانون|قرار|تعليمات|منشور|كتاب دوري|دليل|لائحة|ضريب|ضريبية|تشريع|مذكرة|إرشادات|ارشادات)/i.test(title + " " + u.pathname);
      if (isPdf || relevant) pageUrls.set(u.href, title);
    }

    const candidates = new Map<string, { title: string; page: string; type: string; mime: string }>();
    const pages = [...pageUrls.entries()].slice(0, 26);
    for (const [pageUrl, pageTitle] of pages) {
      if (/\.pdf($|\?)/i.test(new URL(pageUrl).pathname + new URL(pageUrl).search)) {
        candidates.set(pageUrl, { title: pageTitle, page: root.href, type: classify(pageTitle, pageUrl), mime: "application/pdf" });
        continue;
      }
      try {
        const html = pageUrl === root.href ? rootHtml : await fetchHtml(pageUrl);
        linkPattern.lastIndex = 0;
        while ((match = linkPattern.exec(html)) !== null) {
          const u = allowedUrl(match[1], pageUrl, root.hostname);
          const title = htmlText(match[2]);
          if (!u || !title) continue;
          const pdf = /\.pdf($|\?)/i.test(u.pathname + u.search);
          const relevant = /(قانون|قرار|تعليمات|منشور|كتاب دوري|دليل|لائحة|ضريب|تشريع|إرشادات|ارشادات)/i.test(title + " " + u.pathname);
          if (pdf || relevant) {
            candidates.set(u.href, { title, page: pageUrl, type: classify(title, u.href), mime: pdf ? "application/pdf" : "text/html" });
          }
        }
      } catch { /* one unavailable subpage must not stop the source scan */ }
    }

    let inserted = 0;
    for (const [candidateUrl, item] of candidates) {
      const { data: added, error } = await admin.from("tax_import_candidates").upsert({
        firm_id, source_id, title: item.title, source_url: candidateUrl,
        discovered_from_url: item.page, detected_document_type: item.type,
        content_type: item.mime,
      }, { onConflict: "firm_id,source_url", ignoreDuplicates: true }).select("id");
      if (!error) inserted += added?.length ?? 0;
    }
    await admin.from("tax_import_sources").update({ last_scanned_at: new Date().toISOString(), last_scan_status: "success" }).eq("firm_id", firm_id).eq("id", source_id);
    return new Response(JSON.stringify({ scanned_pages: pages.length, discovered: candidates.size, inserted }), { headers: { ...cors, "Content-Type": "application/json" } });
  } catch (error) {
    return new Response(JSON.stringify({ error: String(error) }), { status: 500, headers: { ...cors, "Content-Type": "application/json" } });
  }
});
