import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "npm:@supabase/supabase-js@2.49.1";
import { getDocumentProxy } from "npm:unpdf@1.6.2";

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const PAGE_BATCH_SIZE = 2;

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
  try {
    if (req.method !== "POST") return new Response(JSON.stringify({ error: "POST required" }), { status: 405, headers });
    const supabaseUrl = Deno.env.get("SUPABASE_URL")!;
    const anonKey = getPublishableKey();
    const serviceKey = getServiceKey();
    if (!anonKey || !serviceKey) throw new Error("Supabase publishable and server keys must be configured.");
    const authHeader = req.headers.get("Authorization") ?? "";
    const userClient = createClient(supabaseUrl, anonKey, { global: { headers: { Authorization: authHeader } } });
    const { data: auth, error: authError } = await userClient.auth.getUser();
    if (authError || !auth.user) return new Response(JSON.stringify({ error: "Unauthorized" }), { status: 401, headers });

    const { firm_id, document_id } = await req.json();
    if (!firm_id || !document_id) return new Response(JSON.stringify({ error: "firm_id and document_id are required" }), { status: 400, headers });

    const admin = createClient(supabaseUrl, serviceKey, {
      db: { schema: "taxos_prototype" },
      auth: { persistSession: false, autoRefreshToken: false },
    });
    const { data: membership } = await admin.from("firm_memberships")
      .select("id,role,status").eq("firm_id", firm_id).eq("user_id", auth.user.id)
      .eq("status", "active").maybeSingle();
    if (!membership || !["owner", "admin", "manager"].includes(membership.role)) {
      return new Response(JSON.stringify({ error: "Only firm managers can extract legal documents" }), { status: 403, headers });
    }

    const { data: doc, error: docError } = await admin.from("tax_knowledge_documents")
      .select("id,firm_id,title,storage_path,extracted_text,summary")
      .eq("firm_id", firm_id).eq("id", document_id).single();
    if (docError || !doc) return new Response(JSON.stringify({ error: "Document not found" }), { status: 404, headers });
    if (!doc.storage_path?.toLowerCase().endsWith(".pdf")) {
      return new Response(JSON.stringify({ error: "Text extraction is only available for PDF documents" }), { status: 400, headers });
    }

    const marker = typeof doc.summary === "string" ? doc.summary.match(/TAXOS_NEXT_PAGE=(\d+)/) : null;
    if (doc.extracted_text?.trim() && !marker) {
      return new Response(JSON.stringify({
        success: true, done: true, already_extracted: true,
        extracted_characters: doc.extracted_text.length,
      }), { headers });
    }
    const startPage = marker ? Number(marker[1]) : 1;

    const { data: file, error: fileError } = await admin.storage.from("tax-legal-sources").download(doc.storage_path);
    if (fileError || !file) throw fileError ?? new Error("Stored PDF could not be downloaded");
    const bytes = new Uint8Array(await file.arrayBuffer());
    const pdf = await getDocumentProxy(bytes, { maxImageSize: 16777216 });
    try {
      const totalPages = pdf.numPages;
      if (totalPages < 1 || totalPages > 500) throw new Error("PDF page count is outside the supported range (1–500)");
      if (startPage > totalPages) {
        const currentText = (doc.extracted_text ?? "").trim();
        const summary = currentText.length ? null : "لم يتم العثور على نص قابل للاستخراج داخل صفحات PDF؛ قد يحتاج الملف إلى OCR.";
        const { error } = await admin.from("tax_knowledge_documents").update({ summary })
          .eq("firm_id", firm_id).eq("id", document_id);
        if (error) throw error;
        return new Response(JSON.stringify({ success: true, done: true, total_pages: totalPages, extracted_characters: currentText.length, requires_ocr: !currentText.length }), { headers });
      }

      const endPage = Math.min(startPage + PAGE_BATCH_SIZE - 1, totalPages);
      const pageTexts: string[] = [];
      for (let pageNumber = startPage; pageNumber <= endPage; pageNumber++) {
        const page = await pdf.getPage(pageNumber);
        try {
          const content = await page.getTextContent();
          const pageText = content.items.map((item: any) => {
            if (typeof item.str !== "string") return "";
            return item.str + (item.hasEOL ? "\n" : " ");
          }).join("").replace(/[ \t]+\n/g, "\n").replace(/\n{3,}/g, "\n\n").trim();
          if (pageText) pageTexts.push(pageText);
        } finally {
          await page.cleanup?.();
        }
      }

      const oldText = (doc.extracted_text ?? "").trim();
      const combined = [oldText, ...pageTexts].filter(Boolean).join("\n\n");
      const nextPage = endPage + 1;
      const done = nextPage > totalPages;
      const summary = done
        ? (combined.length ? null : "لم يتم العثور على نص قابل للاستخراج داخل صفحات PDF؛ قد يحتاج الملف إلى OCR.")
        : `استخراج النص جارٍ. أعد الضغط لاستكمال المعالجة. TAXOS_NEXT_PAGE=${nextPage}`;
      const { error: updateError } = await admin.from("tax_knowledge_documents")
        .update({ extracted_text: combined || null, summary })
        .eq("firm_id", firm_id).eq("id", document_id);
      if (updateError) throw updateError;

      return new Response(JSON.stringify({
        success: true, done, start_page: startPage, end_page: endPage,
        total_pages: totalPages, next_page: done ? null : nextPage,
        extracted_characters: combined.length, pages_with_text: pageTexts.length,
        requires_ocr: done && !combined.length,
      }), { headers });
    } finally {
      await pdf.destroy?.();
    }
  } catch (error) {
    console.error("tax-document-extract error", error);
    return new Response(JSON.stringify({ error: String(error) }), { status: 500, headers });
  }
});
