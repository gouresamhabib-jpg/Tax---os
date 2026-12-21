import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "npm:@supabase/supabase-js@2.49.1";

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

function getKey(name: string, legacyName?: string): string {
  const raw = Deno.env.get(name);
  if (raw) {
    try {
      const parsed = JSON.parse(raw);
      if (typeof parsed.default === "string" && parsed.default) return parsed.default;
    } catch { /* use legacy fallback */ }
  }
  return legacyName ? Deno.env.get(legacyName) ?? "" : "";
}

function toBase64(bytes: Uint8Array): string {
  let binary = "";
  const chunkSize = 0x8000;
  for (let i = 0; i < bytes.length; i += chunkSize) {
    binary += String.fromCharCode(...bytes.subarray(i, Math.min(i + chunkSize, bytes.length)));
  }
  return btoa(binary);
}

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  const headers = { ...cors, "Content-Type": "application/json" };
  try {
    if (req.method !== "POST") return Response.json({ error: "POST required" }, { status: 405, headers });
    const supabaseUrl = Deno.env.get("SUPABASE_URL") ?? "";
    const anonKey = getKey("SUPABASE_PUBLISHABLE_KEYS", "SUPABASE_ANON_KEY");
    const serviceKey = getKey("SUPABASE_SECRET_KEYS", "SUPABASE_SERVICE_ROLE_KEY");
    const openAiKey = Deno.env.get("OPENAI_API_KEY") ?? "";
    if (!supabaseUrl || !anonKey || !serviceKey) {
      return Response.json({ error: "Supabase server configuration is incomplete" }, { status: 500, headers });
    }
    if (!openAiKey) {
      return Response.json({ error: "OPENAI_API_KEY is not configured in Supabase Edge Function secrets" }, { status: 503, headers });
    }

    const authHeader = req.headers.get("Authorization") ?? "";
    const userClient = createClient(supabaseUrl, anonKey, { global: { headers: { Authorization: authHeader } } });
    const { data: auth, error: authError } = await userClient.auth.getUser();
    if (authError || !auth.user) return Response.json({ error: "Unauthorized" }, { status: 401, headers });

    const body = await req.json();
    const firmId = body?.firm_id;
    const documentId = body?.document_id;
    if (typeof firmId !== "string" || typeof documentId !== "string") {
      return Response.json({ error: "firm_id and document_id are required" }, { status: 400, headers });
    }

    const admin = createClient(supabaseUrl, serviceKey, {
      db: { schema: "taxos_prototype" },
      auth: { persistSession: false, autoRefreshToken: false },
    });
    const { data: membership } = await admin.from("firm_memberships")
      .select("id,role,status").eq("firm_id", firmId).eq("user_id", auth.user.id)
      .eq("status", "active").maybeSingle();
    if (!membership || !["owner", "admin", "manager"].includes(membership.role)) {
      return Response.json({ error: "Only firm managers can run AI analysis on legal documents" }, { status: 403, headers });
    }

    const { data: doc, error: docError } = await admin.from("tax_knowledge_documents")
      .select("id,firm_id,title,document_type,document_number,document_year,issuing_authority,issued_at,legal_status,source_url,storage_path,extracted_text")
      .eq("firm_id", firmId).eq("id", documentId).single();
    if (docError || !doc) return Response.json({ error: "Document not found" }, { status: 404, headers });

    const model = Deno.env.get("OPENAI_MODEL") || "gpt-4.1-mini";
    let inputContent: Record<string, unknown>[];
    if (doc.extracted_text?.trim()) {
      inputContent = [{ type: "input_text", text: `بيانات المستند: ${JSON.stringify({
        title: doc.title, document_type: doc.document_type, document_number: doc.document_number,
        document_year: doc.document_year, issuing_authority: doc.issuing_authority,
        issued_at: doc.issued_at, legal_status: doc.legal_status, source_url: doc.source_url,
      })}\n\nالنص المستخرج:\n${doc.extracted_text.slice(0, 100000)}` }];
    } else {
      if (!doc.storage_path || !doc.storage_path.toLowerCase().endsWith(".pdf")) {
        return Response.json({ error: "No extracted text or supported PDF source is available" }, { status: 422, headers });
      }
      const { data: file, error: fileError } = await admin.storage.from("tax-legal-sources").download(doc.storage_path);
      if (fileError || !file) throw new Error("The stored PDF could not be downloaded");
      if (file.size > 15 * 1024 * 1024) return Response.json({ error: "PDF exceeds the 15 MB AI analysis limit" }, { status: 413, headers });
      const bytes = new Uint8Array(await file.arrayBuffer());
      inputContent = [
        { type: "input_text", text: `حلل المستند القانوني المرفق. بياناته: ${JSON.stringify({
          title: doc.title, document_type: doc.document_type, document_number: doc.document_number,
          document_year: doc.document_year, issuing_authority: doc.issuing_authority,
          issued_at: doc.issued_at, legal_status: doc.legal_status, source_url: doc.source_url,
        })}` },
        { type: "input_file", filename: "tax-source.pdf", file_data: `data:application/pdf;base64,${toBase64(bytes)}` },
      ];
    }

    // The Responses API requires the word JSON in the user message when json_object is selected.\n    // Keep this instruction in the user input for both text-based and file-based analysis.
    inputContent.push({ type: "input_text", text: "أخرج النتيجة النهائية في JSON صالح (JSON object) بالمفاتيح المطلوبة فقط." });

    const instructions = `أنت مساعد بحث وتحليل ضريبي مصري داخل TaxOS. حلل المصدر المقدم فقط ولا تخترع نصوص مواد أو أرقام قرارات أو تواريخ أو نسب. اكتب بالعربية المهنية الواضحة. افصل بين ما ينص عليه المستند صراحة وما تستنتجه. إذا كان النص غير كافٍ أو غير واضح فاذكر ذلك. لا تقدم رأيًا نهائيًا ملزمًا ولا تفترض أن النص ما زال ساريًا دون دليل من المصدر. أخرج JSON صالحًا فقط بالمفاتيح: document_overview (ملخص موجز)، key_provisions (مصفوفة أحكام رئيسية مع reference إن وجد)، effective_dates (مصفوفة تواريخ وأثرها)، taxpayer_impacts (مصفوفة آثار عملية)، required_actions (مصفوفة إجراءات)، risks_and_ambiguities (مصفوفة نقاط تحتاج تحقق)، source_limitations (مصفوفة حدود التحليل)، confidence (low|medium|high)، human_review_required (true). لا تستنتج أرقام مواد غير موجودة.`;

    const aiResponse = await fetch("https://api.openai.com/v1/responses", {
      method: "POST",
      headers: { "Authorization": `Bearer ${openAiKey}`, "Content-Type": "application/json" },
      body: JSON.stringify({
        model,
        instructions,
        input: [{ role: "user", content: inputContent }],
        text: { format: { type: "json_object" } },
        max_output_tokens: 6000,
      }),
      signal: AbortSignal.timeout(120000),
    });
    const aiBody = await aiResponse.json().catch(() => ({}));
    if (!aiResponse.ok) {
      console.error("OpenAI response error", aiResponse.status, aiBody?.error?.type ?? "unknown");
      return Response.json({ error: "AI provider request failed", provider_status: aiResponse.status }, { status: 502, headers });
    }
    const outputText = (aiBody.output ?? []).flatMap((item: any) => item.content ?? [])
      .filter((part: any) => part.type === "output_text").map((part: any) => part.text).join("\n");
    if (!outputText) throw new Error("AI provider returned no analysis text");
    let analysis: Record<string, unknown>;
    try { analysis = JSON.parse(outputText); }
    catch { throw new Error("AI provider returned an invalid structured response"); }
    analysis.human_review_required = true;

    const { data: saved, error: saveError } = await admin.from("tax_ai_document_analyses").insert({
      firm_id: firmId, document_id: documentId, requested_by: auth.user.id,
      provider: "openai", model, status: "completed", result: analysis,
    }).select("id,created_at,model,status").single();
    if (saveError) throw saveError;

    return Response.json({
      success: true, analysis_id: saved.id, created_at: saved.created_at,
      model: saved.model, status: saved.status, analysis,
      notice: "تحليل مساعد مولّد بالذكاء الاصطناعي، ويستلزم مراجعة بشرية قبل الاعتماد.",
    }, { headers });
  } catch (error) {
    console.error("tax-ai-document-analyze error", error);
    return Response.json({ error: error instanceof Error ? error.message : "Unexpected analysis error" }, { status: 500, headers });
  }
});