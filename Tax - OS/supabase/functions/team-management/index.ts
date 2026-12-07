import { createClient } from "npm:@supabase/supabase-js@2";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, apikey, content-type, x-client-info",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

const allowedRoles = new Set(["admin", "manager", "accountant", "reviewer", "staff", "read_only"]);
const schemaName = "taxos_prototype";

function response(body: unknown, status = 200) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, "Content-Type": "application/json" },
  });
}

function isUuid(value: unknown): value is string {
  return typeof value === "string" &&
    /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i.test(value);
}

function normalizeEmail(value: unknown): string | null {
  if (typeof value !== "string") return null;
  const email = value.trim().toLowerCase();
  return /^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email) ? email : null;
}

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
  if (req.method !== "POST") return response({ error: "Method not allowed" }, 405);

  try {
    const authorization = req.headers.get("Authorization");
    if (!authorization?.startsWith("Bearer ")) return response({ error: "Authentication required" }, 401);

    const url = Deno.env.get("SUPABASE_URL");
    const publishableKeys = JSON.parse(Deno.env.get("SUPABASE_PUBLISHABLE_KEYS") ?? "{}");
    const secretKeys = JSON.parse(Deno.env.get("SUPABASE_SECRET_KEYS") ?? "{}");
    const publishableKey = publishableKeys.default ?? Deno.env.get("SUPABASE_ANON_KEY");
    const secretKey = secretKeys.default ?? Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
    if (!url || !publishableKey || !secretKey) {
      return response({ error: "Supabase function keys are not configured" }, 500);
    }

    const token = authorization.slice("Bearer ".length);
    const userClient = createClient(url, publishableKey, {
      global: { headers: { Authorization: authorization } },
      auth: { persistSession: false, autoRefreshToken: false },
    });
    const adminClient = createClient(url, secretKey, {
      auth: { persistSession: false, autoRefreshToken: false },
    });

    const { data: authData, error: authError } = await userClient.auth.getUser(token);
    const user = authData.user;
    if (authError || !user?.id || !user.email) return response({ error: "Invalid session" }, 401);

    const body = await req.json();
    const action = body?.action;

    if (action === "accept_pending") {
      const { data: pending, error: pendingError } = await adminClient
        .schema(schemaName)
        .from("firm_memberships")
        .select("id, firm_id, role")
        .eq("user_id", user.id)
        .eq("status", "invited");
      if (pendingError) throw pendingError;

      for (const membership of pending ?? []) {
        const { error: updateError } = await adminClient
          .schema(schemaName)
          .from("firm_memberships")
          .update({ status: "active", updated_at: new Date().toISOString() })
          .eq("id", membership.id)
          .eq("status", "invited");
        if (updateError) throw updateError;

        const { error: eventError } = await adminClient
          .schema(schemaName)
          .from("firm_membership_events")
          .insert({
            firm_id: membership.firm_id,
            membership_id: membership.id,
            actor_user_id: user.id,
            event_type: "accepted",
            email: user.email.toLowerCase(),
            old_role: membership.role,
            new_role: membership.role,
            old_status: "invited",
            new_status: "active",
          });
        if (eventError) throw eventError;
      }
      return response({ accepted: pending?.length ?? 0 });
    }

    const firmId = body?.firm_id;
    if (!isUuid(firmId)) return response({ error: "A valid firm_id is required" }, 400);

    const { data: actor, error: actorError } = await userClient
      .schema(schemaName)
      .from("firm_memberships")
      .select("id, role, status")
      .eq("firm_id", firmId)
      .eq("user_id", user.id)
      .eq("status", "active")
      .maybeSingle();
    if (actorError) throw actorError;
    if (!actor || !["owner", "admin", "manager"].includes(actor.role)) {
      return response({ error: "Active office management membership required" }, 403);
    }

    if (action === "list_team") {
      const { data: memberships, error: membersError } = await adminClient
        .schema(schemaName)
        .from("firm_memberships")
        .select("id, user_id, role, status, created_at")
        .eq("firm_id", firmId)
        .order("created_at", { ascending: true });
      if (membersError) throw membersError;

      const members = await Promise.all((memberships ?? []).map(async (membership) => {
        const { data: authUser, error: authUserError } =
          await adminClient.auth.admin.getUserById(membership.user_id);
        if (authUserError) throw authUserError;
        const account = authUser.user;
        const displayName =
          (typeof account?.user_metadata?.full_name === "string" && account.user_metadata.full_name.trim()) ||
          (typeof account?.user_metadata?.name === "string" && account.user_metadata.name.trim()) ||
          account?.email ||
          "";
        return {
          membership_id: membership.id,
          user_id: membership.user_id,
          display_name: displayName,
          email: account?.email ?? "",
          role: membership.role,
          status: membership.status,
          created_at: membership.created_at,
        };
      }));
      return response({ members });
    }

    if (!["owner", "admin"].includes(actor.role)) {
      return response({ error: "Only office owners and admins can manage team access" }, 403);
    }

    if (action === "invite") {
      const email = normalizeEmail(body?.email);
      const role = body?.role;
      if (!email) return response({ error: "Enter a valid email address" }, 400);
      if (typeof role !== "string" || !allowedRoles.has(role)) {
        return response({ error: "The selected role cannot be assigned" }, 400);
      }
      if (role === "admin" && actor.role !== "owner") {
        return response({ error: "Only the office owner can invite an admin" }, 403);
      }

      let existingUser: { id: string; email?: string } | null = null;
      for (let page = 1; page <= 20; page++) {
        const { data, error } = await adminClient.auth.admin.listUsers({ page, perPage: 1000 });
        if (error) throw error;
        const found = data.users.find((candidate) => candidate.email?.toLowerCase() === email);
        if (found) {
          existingUser = { id: found.id, email: found.email };
          break;
        }
        if (data.users.length < 1000) break;
      }

      // Existing accounts are linked only as pending invitations. The account
      // becomes an active firm member when that exact user authenticates and the
      // accept_pending action runs in OfficeSessionGate.
      if (existingUser) {
        const { data: prior, error: priorError } = await adminClient
          .schema(schemaName)
          .from("firm_memberships")
          .select("id, role, status")
          .eq("firm_id", firmId)
          .eq("user_id", existingUser.id)
          .maybeSingle();
        if (priorError) throw priorError;

        if (prior && prior.status !== "revoked") {
          return response({
            error: prior.status === "active"
              ? "This person is already a member of the office"
              : "An invitation or membership already exists for this person",
          }, 409);
        }

        let membershipId: string;
        if (prior) {
          const { data, error } = await adminClient
            .schema(schemaName)
            .from("firm_memberships")
            .update({ role, status: "invited", updated_at: new Date().toISOString() })
            .eq("id", prior.id)
            .select("id")
            .single();
          if (error) throw error;
          membershipId = data.id;
        } else {
          const { data, error } = await adminClient
            .schema(schemaName)
            .from("firm_memberships")
            .insert({ firm_id: firmId, user_id: existingUser.id, role, status: "invited" })
            .select("id")
            .single();
          if (error) throw error;
          membershipId = data.id;
        }

        const { error: eventError } = await adminClient
          .schema(schemaName)
          .from("firm_membership_events")
          .insert({
            firm_id: firmId,
            membership_id: membershipId,
            actor_user_id: user.id,
            event_type: "invited",
            email,
            old_role: prior?.role ?? null,
            new_role: role,
            old_status: prior?.status ?? null,
            new_status: "invited",
          });
        if (eventError) throw eventError;

        return response({
          membership_id: membershipId,
          notification_sent: false,
          existing_account: true,
          activation: "next_sign_in",
        });
      }

      const { data: invitation, error: invitationError } =
        await adminClient.auth.admin.inviteUserByEmail(email, {
          redirectTo: "https://taxos-office.pages.dev",
        });
      if (invitationError) return response({ error: invitationError.message }, 400);
      if (!invitation.user?.id) throw new Error("Auth invitation did not return a user id");
      const targetUserId = invitation.user.id;
      const notificationSent = true;

      const { data: prior, error: priorError } = await adminClient
        .schema(schemaName)
        .from("firm_memberships")
        .select("id, role, status")
        .eq("firm_id", firmId)
        .eq("user_id", targetUserId)
        .maybeSingle();
      if (priorError) throw priorError;

      if (prior && prior.status !== "revoked") {
        return response({ error: prior.status === "active" ? "This person is already a member of the office" : "An invitation or membership already exists for this person" }, 409);
      }

      let membershipId: string;
      if (prior) {
        const { data, error } = await adminClient
          .schema(schemaName)
          .from("firm_memberships")
          .update({ role, status: "invited", updated_at: new Date().toISOString() })
          .eq("id", prior.id)
          .select("id")
          .single();
        if (error) throw error;
        membershipId = data.id;
      } else {
        const { data, error } = await adminClient
          .schema(schemaName)
          .from("firm_memberships")
          .insert({ firm_id: firmId, user_id: targetUserId, role, status: "invited" })
          .select("id")
          .single();
        if (error) throw error;
        membershipId = data.id;
      }

      const { error: eventError } = await adminClient
        .schema(schemaName)
        .from("firm_membership_events")
        .insert({
          firm_id: firmId,
          membership_id: membershipId,
          actor_user_id: user.id,
          event_type: "invited",
          email,
          old_role: prior?.role ?? null,
          new_role: role,
          old_status: prior?.status ?? null,
          new_status: "invited",
        });
      if (eventError) throw eventError;

      return response({ membership_id: membershipId, notification_sent: notificationSent });
    }

    const membershipId = body?.membership_id;
    if (!isUuid(membershipId)) return response({ error: "A valid membership_id is required" }, 400);

    const { data: target, error: targetError } = await adminClient
      .schema(schemaName)
      .from("firm_memberships")
      .select("id, user_id, role, status")
      .eq("firm_id", firmId)
      .eq("id", membershipId)
      .maybeSingle();
    if (targetError) throw targetError;
    if (!target) return response({ error: "Team member not found" }, 404);
    if (target.role === "owner") return response({ error: "The office owner cannot be changed from this screen" }, 403);
    if (target.user_id === user.id) return response({ error: "You cannot change your own office access" }, 403);
    if (target.role === "admin" && actor.role !== "owner") {
      return response({ error: "Only the office owner can change another admin" }, 403);
    }

    let update: Record<string, unknown>;
    let eventType: string;
    let nextRole = target.role;
    let nextStatus = target.status;

    if (action === "update_role") {
      const role = body?.role;
      if (typeof role !== "string" || !allowedRoles.has(role)) {
        return response({ error: "The selected role cannot be assigned" }, 400);
      }
      if (role === "admin" && actor.role !== "owner") {
        return response({ error: "Only the office owner can assign the admin role" }, 403);
      }
      if (target.status === "revoked") return response({ error: "Revoked memberships cannot be edited" }, 409);
      nextRole = role;
      update = { role, updated_at: new Date().toISOString() };
      eventType = "role_changed";
    } else {
      const transitions: Record<string, { status: string; event: string }> = {
        suspend: { status: "suspended", event: "suspended" },
        reactivate: { status: "active", event: "reactivated" },
        revoke: { status: "revoked", event: "revoked" },
        cancel_invite: { status: "revoked", event: "invitation_cancelled" },
      };
      const transition = transitions[action];
      if (!transition) return response({ error: "Unsupported team action" }, 400);
      if (action === "cancel_invite" && target.status !== "invited") {
        return response({ error: "Only pending invitations can be cancelled" }, 409);
      }
      if (action === "suspend" && target.status !== "active") {
        return response({ error: "Only active members can be suspended" }, 409);
      }
      if (action === "reactivate" && target.status !== "suspended") {
        return response({ error: "Only suspended members can be reactivated" }, 409);
      }
      if (action === "revoke" && target.status === "revoked") {
        return response({ error: "This membership is already revoked" }, 409);
      }
      nextStatus = transition.status;
      update = { status: nextStatus, updated_at: new Date().toISOString() };
      eventType = transition.event;
    }

    const { data: targetAuth, error: targetAuthError } = await adminClient.auth.admin.getUserById(target.user_id);
    if (targetAuthError) throw targetAuthError;

    const { error: updateError } = await adminClient
      .schema(schemaName)
      .from("firm_memberships")
      .update(update)
      .eq("firm_id", firmId)
      .eq("id", membershipId);
    if (updateError) throw updateError;

    const { error: eventError } = await adminClient
      .schema(schemaName)
      .from("firm_membership_events")
      .insert({
        firm_id: firmId,
        membership_id: membershipId,
        actor_user_id: user.id,
        event_type: eventType,
        email: targetAuth.user?.email?.toLowerCase() ?? null,
        old_role: target.role,
        new_role: nextRole,
        old_status: target.status,
        new_status: nextStatus,
      });
    if (eventError) throw eventError;

    return response({ success: true, role: nextRole, status: nextStatus });
  } catch (error) {
    console.error("team-management error", error);
    return response({ error: error instanceof Error ? error.message : "Unexpected error" }, 500);
  }
});
