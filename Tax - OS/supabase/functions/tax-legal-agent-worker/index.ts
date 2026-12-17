import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "npm:@supabase/supabase-js@2.49.1";

function getServiceKey(): string {
  const raw = Deno.env.get("SUPABASE_SECRET_KEYS");
  if (raw) {
    try {
      const parsed = JSON.parse(raw);
      if (typeof parsed.default === "string" && parsed.default.length > 0) return parsed.default;
    } catch { /* fall back to legacy service role key */ }
  }
  return Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "";
}
const WORKER_ID = "taxos-legal-worker";

Deno.serve(async (req: Request) => {
  if (req.method !== "POST") return Response.json({ error: "POST required" }, { status: 405 });
  const service = getServiceKey();
  const legacy = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "";
  const supabaseUrl = Deno.env.get("SUPABASE_URL") ?? "";
  if (!service || !supabaseUrl || (req.headers.get("apikey") !== service && req.headers.get("Authorization") !== `Bearer ${legacy}`)) {
    return Response.json({ error: "Unauthorized worker request" }, { status: 401 });
  }
  const adminKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? service;
  const admin = createClient(supabaseUrl, adminKey, { db: { schema: "taxos_prototype" }, auth: { persistSession: false, autoRefreshToken: false } });
  const workerId = `${WORKER_ID}:${crypto.randomUUID()}`;
  const summary = { recovered: 0, enqueued: 0, claimed: 0, succeeded: 0, retrying: 0, dead_lettered: 0, errors: [] as string[] };
  try {
    const { data: recovered, error: recoverError } = await admin.rpc("recover_stale_tax_agent_jobs");
    if (recoverError) throw recoverError;
    summary.recovered = Number(recovered ?? 0);
    const { data: enqueued, error: enqueueError } = await admin.rpc("enqueue_due_tax_source_scans", { p_limit: 50 });
    if (enqueueError) throw enqueueError;
    summary.enqueued = Number(enqueued ?? 0);
    const { data: jobs, error: claimError } = await admin.rpc("claim_tax_agent_jobs", { p_worker_id: workerId, p_limit: 1 });
    if (claimError) throw claimError;
    summary.claimed = jobs?.length ?? 0;
    for (const job of jobs ?? []) {
      try {
        if (job.job_type !== "source_scan" || !job.source_id) throw new Error(`Unsupported job type or missing source_id: ${job.job_type}`);
        const response = await fetch(`${supabaseUrl}/functions/v1/tax-source-discovery`, {
          method: "POST",
          headers: { "apikey": service, "Content-Type": "application/json" },
          body: JSON.stringify({ firm_id: job.firm_id, source_id: job.source_id, agent_job_id: job.id }),
          signal: AbortSignal.timeout(140_000),
        });
        const body = await response.json().catch(() => ({}));
        if (!response.ok || body.success !== true) throw new Error(String(body.error ?? `Source scanner returned HTTP ${response.status}`));
        const now = new Date().toISOString();
        const { error: finishError } = await admin.from("tax_agent_jobs").update({
          status: "succeeded", result: body, completed_at: now, updated_at: now,
          locked_at: null, locked_by: null, heartbeat_at: null, lease_expires_at: null,
          last_error_code: null, last_error: null,
        }).eq("id", job.id).eq("locked_by", workerId);
        if (finishError) throw finishError;
        summary.succeeded++;
      } catch (error) {
        const message = error instanceof Error ? error.message : String(error);
        const terminal = Number(job.attempts) >= Number(job.max_attempts);
        const delaySeconds = Math.min(21_600, 30 * (2 ** Math.max(0, Number(job.attempts) - 1)));
        const now = new Date().toISOString();
        const { error: updateError } = await admin.from("tax_agent_jobs").update({
          status: terminal ? "dead_letter" : "retry_wait",
          available_at: new Date(Date.now() + delaySeconds * 1000).toISOString(),
          completed_at: terminal ? now : null, updated_at: now,
          locked_at: null, locked_by: null, heartbeat_at: null, lease_expires_at: null,
          last_error_code: "WORKER_JOB_FAILED", last_error: message.slice(0, 2000),
        }).eq("id", job.id).eq("locked_by", workerId);
        if (updateError) summary.errors.push(`Job ${job.id} update: ${updateError.message}`);
        if (terminal) summary.dead_lettered++; else summary.retrying++;
        summary.errors.push(`Job ${job.id}: ${message}`);
      }
    }
    return Response.json({ success: true, worker_id: workerId, ...summary });
  } catch (error) {
    const message = error instanceof Error ? error.message : String(error);
    return Response.json({ success: false, error: message, worker_id: workerId, ...summary }, { status: 500 });
  }
});