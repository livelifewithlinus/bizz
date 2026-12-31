import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "npm:@supabase/supabase-js@2";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

function reply(body: Record<string, unknown>, status = 200) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, "Content-Type": "application/json" },
  });
}

function passwordProblem(password: unknown) {
  if (typeof password !== "string") return "Enter a new password.";
  if (password.length < 8) return "Use at least 8 characters.";
  if (password.length > 72) return "Use 72 characters or fewer.";
  if (!/[A-Za-z]/.test(password) || !/[0-9]/.test(password)) return "Include at least one letter and one number.";
  return null;
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
  if (req.method !== "POST") return reply({ error: "Method not allowed." }, 405);

  const authorization = req.headers.get("Authorization");
  if (!authorization?.startsWith("Bearer ")) return reply({ error: "Sign in to continue." }, 401);

  let payload: { businessId?: unknown; membershipId?: unknown; password?: unknown };
  try {
    payload = await req.json();
  } catch {
    return reply({ error: "Invalid request." }, 400);
  }

  const { businessId, membershipId, password } = payload;
  if (typeof businessId !== "string" || !UUID.test(businessId) || typeof membershipId !== "string" || !UUID.test(membershipId)) {
    return reply({ error: "Invalid request." }, 400);
  }
  const problem = passwordProblem(password);
  if (problem) return reply({ error: problem }, 400);

  const supabaseUrl = Deno.env.get("SUPABASE_URL")!;
  const anonKey = Deno.env.get("SUPABASE_ANON_KEY")!;
  const serviceRoleKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;

  // Act as the caller so the database proves identity and ownership on every request.
  const caller = createClient(supabaseUrl, anonKey, {
    global: { headers: { Authorization: authorization } },
    auth: { persistSession: false, autoRefreshToken: false },
  });

  const { data: userData, error: userError } = await caller.auth.getUser();
  if (userError || !userData.user) return reply({ error: "Sign in to continue." }, 401);

  const { data: targetUserId, error: authorizeError } = await caller
    .schema("biztrack")
    .rpc("owner_authorize_staff_password_reset", { p_business: businessId, p_membership: membershipId });
  if (authorizeError || typeof targetUserId !== "string") {
    const message = authorizeError?.message || "You cannot change this employee's password.";
    if (/permission|owner account/i.test(message)) return reply({ error: message }, 403);
    if (/not found/i.test(message)) return reply({ error: message }, 404);
    return reply({ error: message }, 400);
  }

  const admin = createClient(supabaseUrl, serviceRoleKey, {
    auth: { persistSession: false, autoRefreshToken: false },
  });
  const { error: updateError } = await admin.auth.admin.updateUserById(targetUserId, { password: password as string });
  if (updateError) {
    console.error("Staff password update failed:", updateError.message);
    return reply({ error: updateError.message || "The password could not be changed." }, 400);
  }

  const { error: auditError } = await caller
    .schema("biztrack")
    .rpc("owner_record_staff_password_reset", { p_business: businessId, p_membership: membershipId });
  if (auditError) console.error("Staff password audit record failed:", auditError.message);

  return reply({ updated: true });
});
