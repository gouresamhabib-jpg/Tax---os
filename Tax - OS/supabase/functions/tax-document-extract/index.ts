import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "npm:@supabase/supabase-js@2.49.1";
import { getDocumentProxy } from "npm:unpdf@1.6.2";

const commonArabicLegalWords = new Set([
  "الممول", "الممولين", "الضريبة", "الضرائب", "ضريبة", "التصرفات", "العقارية",
  "مصلحة", "المصرية", "القانون", "المادة", "القرار", "اللائحة", "الوزارية",
  "السداد", "المستحق", "الإقرار", "البيع", "العقار", "العقد", "التنازل",
  "الملكية", "المنظومة", "التطبيق", "الحساب", "الطلب", "الرسوم", "الإعفاء",
  "الإعفاءات", "الفقرة", "تاريخ", "السنة", "مصر", "المكلف", "المكلفين",
  "المستندات", "التسجيل", "الضريبي", "الجهة", "الممول", "المصلحة",
].map(normalizeArabicToken));

function normalizeArabicToken(token: string): string {
  return token.toLowerCase()
    .replace(/[ًٌٍَُِّْٰـ]/gu, "")
    .replace(/[أإآٱ]/gu, "ا")
    .replace(/ى/gu, "ي")
    .replace(/ة/gu, "ه")
    .replace(/[^\p{L}\p{N}]/gu, "");
}

function textQuality(text: string): number {
  const chars = Math.max(1, text.length);
  const whitespace = (text.match(/\s/gu) ?? []).length / chars;
  const tokens = text.trim().split(/\s+/u).filter(Boolean);
  const longTokens = tokens.filter((token) => token.length > 30).length / Math.max(1, tokens.length);
  const maxToken = tokens.reduce((max, token) => Math.max(max, token.length), 0);
  const knownWords = tokens.filter((token) => commonArabicLegalWords.has(normalizeArabicToken(token))).length
    / Math.max(1, tokens.length);
  return whitespace * 0.6 + knownWords * 0.6 - longTokens * 0.5 - (maxToken > 80 ? 0.03 : 0);
}

async function convertPdfWithCloudflare(bytes: Uint8Array): Promise<string | null> {
  const accountId = Deno.env.get("CLOUDFLARE_ACCOUNT_ID") ?? "";
  const token = Deno.env.get("CLOUDFLARE_API_TOKEN") ?? "";
  if (!accountId || !token) return null;
  try {
    const form = new FormData();
    const pdfBuffer = new ArrayBuffer(bytes.byteLength);
    new Uint8Array(pdfBuffer).set(bytes);
    form.append("files", new Blob([pdfBuffer], { type: "application/pdf" }), "tax-source.pdf");
    form.append("conversionOptions", JSON.stringify({
      output: { format: "text" },
      pdf: { metadata: false },
    }));
    const response = await fetch(
      `https://api.cloudflare.com/client/v4/accounts/${accountId}/ai/tomarkdown`,
      {
        method: "POST",
        headers: { Authorization: `Bearer ${token}` },
        body: form,
        signal: AbortSignal.timeout(120000),
      },
    );
    if (!response.ok) return null;
    const body = await response.json().catch(() => ({}));
    if (body?.success !== true) return null;
    const result = body?.result?.[0];
    if (result?.format !== "text" && result?.format !== "markdown") return null;
    const converted = typeof result.data === "string" ? result.data.trim() : "";
    if (converted.length < 500) return null;
    return converted;
  } catch {
    return null;
  }
}

function isLowQualityText(text: string): boolean {
  const tokens = text.trim().split(/\s+/u).filter(Boolean);
  const maxToken = tokens.reduce((max, token) => Math.max(max, token.length), 0);
  const whitespace = (text.match(/\s/gu) ?? []).length / Math.max(1, text.length);
  const longTokenRatio = tokens.filter((token) => token.length > 30).length / Math.max(1, tokens.length);
  return whitespace < 0.07 || (whitespace < 0.13 && (maxToken > 80 || longTokenRatio > 0.015));
}

async function repairArabicSpacing(source: string): Promise<string | null> {
  const accountId = Deno.env.get("CLOUDFLARE_ACCOUNT_ID") ?? "";
  const token = Deno.env.get("CLOUDFLARE_API_TOKEN") ?? "";
  if (!accountId || !token) return null;
  const model = Deno.env.get("CLOUDFLARE_TEXT_REPAIR_MODEL") || "@cf/meta/llama-3.3-70b-instruct-fp8-fast";
  const chunks: string[] = [];
  for (let offset = 0; offset < source.length; offset += 2800) {
    const chunk = source.slice(offset, offset + 2800);
    if (!isLowQualityText(chunk)) {
      chunks.push(chunk);
      continue;
    }
    try {
      const response = await fetch(
        `https://api.cloudflare.com/client/v4/accounts/${accountId}/ai/v1/chat/completions`,
        {
          method: "POST",
          headers: { Authorization: `Bearer ${token}`, "Content-Type": "application/json" },
          body: JSON.stringify({
            model,
            messages: [
              {
                role: "system",
                content: "أنت أداة لإعادة توزيع المسافات فقط في نص عربي مستخرج من PDF. أعد النص نفسه مع إضافة المسافات وفواصل الأسطر المفقودة بين الكلمات. ممنوع تغيير أو تصحيح أو حذف أو إضافة أو إعادة ترتيب أي حرف أو رقم أو علامة ترقيم. حافظ على تسلسل جميع المحارف غير البيضاء كما هو حرفيًا. أخرج JSON صالحًا فقط بالشكل {\"text\":\"...\"}.",
              },
              {
                role: "user",
                content: `أعد توزيع المسافات فقط في النص التالي، مع الحفاظ على كل المحارف الأخرى حرفيًا:\n${JSON.stringify(chunk)}`,
              },
            ],
            response_format: { type: "json_object" },
            max_tokens: 5000,
            temperature: 0,
          }),
          signal: AbortSignal.timeout(60000),
        },
      );
      if (!response.ok) {
        chunks.push(chunk);
        continue;
      }
      const body = await response.json().catch(() => ({}));
      const content = body?.choices?.[0]?.message?.content;
      if (typeof content !== "string") {
        chunks.push(chunk);
        continue;
      }
      const parsed = JSON.parse(content);
      const candidate = typeof parsed.text === "string" ? parsed.text : "";
      if (candidate.replace(/\s/gu, "") === chunk.replace(/\s/gu, "") &&
          textQuality(candidate) > textQuality(chunk) + 0.005) {
        chunks.push(candidate);
      } else {
        chunks.push(chunk);
      }
    } catch {
      chunks.push(chunk);
    }
  }
  const repaired = chunks.join("");
  return textQuality(repaired) > textQuality(source) + 0.005 ? repaired : null;
}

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

    const requestBody = await req.json();
    const { firm_id, document_id } = requestBody;
    const forceReprocess = requestBody?.force_reprocess === true;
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
      .select("id,firm_id,title,storage_path,extracted_text,summary,extraction_quality")
      .eq("firm_id", firm_id).eq("id", document_id).single();
    if (docError || !doc) return new Response(JSON.stringify({ error: "Document not found" }), { status: 404, headers });
    if (!doc.storage_path?.toLowerCase().endsWith(".pdf")) {
      return new Response(JSON.stringify({ error: "Text extraction is only available for PDF documents" }), { status: 400, headers });
    }

    const marker = typeof doc.summary === "string" ? doc.summary.match(/TAXOS_NEXT_PAGE=(\d+)/) : null;
    const needsRepair = doc.extraction_quality === "needs_repair" || forceReprocess;
    if (doc.extracted_text?.trim() && !marker && !needsRepair) {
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

      const oldText = marker
        ? (doc.extracted_text ?? "").trim()
        : needsRepair ? "" : (doc.extracted_text ?? "").trim();
      let combined = [oldText, ...pageTexts].filter(Boolean).join("\n\n");
      const nextPage = endPage + 1;
      const done = nextPage > totalPages;
      let extractionQuality = "pending";
      let repaired = false;

      if (done && combined.length) {
        const originalQuality = textQuality(combined);
        if (isLowQualityText(combined)) {
          const alternateText = await convertPdfWithCloudflare(bytes);
          if (alternateText &&
              alternateText.length >= combined.length * 0.6 &&
              alternateText.length <= combined.length * 1.6 &&
              textQuality(alternateText) > textQuality(combined) + 0.005) {
            combined = alternateText;
            repaired = true;
          }
        }
        if (isLowQualityText(combined)) {
          const repairedText = await repairArabicSpacing(combined);
          if (repairedText && textQuality(repairedText) > textQuality(combined) + 0.005) {
            combined = repairedText;
            repaired = true;
          }
        }
        extractionQuality = isLowQualityText(combined)
          ? "repair_failed"
          : repaired ? "repaired" : (textQuality(combined) > originalQuality + 0.005 ? "repaired" : "good");
      } else if (done) {
        extractionQuality = "repair_failed";
      }

      const summary = !done
        ? `استخراج النص جارٍ. أعد الضغط لاستكمال المعالجة. TAXOS_NEXT_PAGE=${nextPage}`
        : combined.length
          ? (extractionQuality === "repair_failed"
              ? "النص المستخرج منخفض الجودة ويحتاج مراجعة OCR قبل الاعتماد في البحث القانوني."
              : null)
          : "لم يتم العثور على نص قابل للاستخراج داخل صفحات PDF؛ قد يحتاج الملف إلى OCR.";
      const { error: updateError } = await admin.from("tax_knowledge_documents")
        .update({
          extracted_text: combined || null,
          summary,
          extraction_quality: extractionQuality,
        })
        .eq("firm_id", firm_id).eq("id", document_id);
      if (updateError) throw updateError;

      return new Response(JSON.stringify({
        success: true, done, start_page: startPage, end_page: endPage,
        total_pages: totalPages, next_page: done ? null : nextPage,
        extracted_characters: combined.length, pages_with_text: pageTexts.length,
        extraction_quality: extractionQuality, repaired,
        requires_ocr: done && extractionQuality === "repair_failed",
      }), { headers });
    } finally {
      await pdf.destroy?.();
    }
  } catch (error) {
    console.error("tax-document-extract error", error);
    return new Response(JSON.stringify({ error: String(error) }), { status: 500, headers });
  }
});
