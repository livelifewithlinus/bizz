import { createClient } from "@supabase/supabase-js";

const url = import.meta.env.VITE_SUPABASE_URL;
const key = import.meta.env.VITE_SUPABASE_PUBLISHABLE_KEY;

export const supabaseConfigured = Boolean(url && key);
export const supabase = supabaseConfigured
  ? createClient(url, key, {
      auth: { persistSession: true, autoRefreshToken: true, detectSessionInUrl: true },
      db: { schema: "biztrack" },
    })
  : null;

export const biztrackDb = () => {
  if (!supabase) throw new Error("Cloud sync is not configured. Add the BizTrack Supabase environment variables.");
  return supabase.schema("biztrack");
};

export async function createWorkspace(name, currency = "KES") {
  const { data, error } = await biztrackDb().rpc("create_business", {
    p_name: name,
    p_currency_code: currency,
  });
  if (error) throw error;
  return data;
}

export async function getMyWorkspaces() {
  const { data: userResult, error: userError } = await supabase.auth.getUser();
  if (userError) throw userError;
  if (!userResult.user) return [];
  const { data, error } = await biztrackDb()
    .from("businesses")
    .select("id,name,currency_code,owner_id,status,created_at")
    .order("created_at", { ascending: true });
  if (error) throw error;
  return data ?? [];
}

export async function signIn(email, password) {
  const { data, error } = await supabase.auth.signInWithPassword({ email: email.trim().toLowerCase(), password });
  if (error) throw error;
  const workspaces = await getMyWorkspaces();
  if (workspaces.length && !workspaces.some(workspace => workspace.owner_id === data.user.id)) {
    await supabase.auth.signOut();
    throw new Error("This sign-in is reserved for the business Owner. Staff should use their emailed login link.");
  }
  return data;
}

export async function sendStaffLoginLink(email) {
  const normalizedEmail = email.trim().toLowerCase();
  if (!normalizedEmail) throw new Error("Enter your invited email address.");
  const { error } = await supabase.auth.signInWithOtp({
    email: normalizedEmail,
    options: {
      emailRedirectTo: window.location.origin,
      shouldCreateUser: false,
    },
  });
  if (error) throw error;
}

export async function signUp(email, password, fullName) {
  const { data, error } = await supabase.auth.signUp({
    email,
    password,
    options: { data: { full_name: fullName }, emailRedirectTo: window.location.href },
  });
  if (error) throw error;
  return data;
}


async function sha256Hex(value) {
  const bytes = new TextEncoder().encode(value);
  const digest = await crypto.subtle.digest("SHA-256", bytes);
  return Array.from(new Uint8Array(digest), b => b.toString(16).padStart(2, "0")).join("");
}

export async function createEmployeeInvitation(businessId, email, roleId) {
  const normalizedEmail = email.trim().toLowerCase();
  const bytes = crypto.getRandomValues(new Uint8Array(32));
  const token = Array.from(bytes, b => b.toString(16).padStart(2, "0")).join("");
  const tokenHash = await sha256Hex(token);
  const { data: invitationId, error } = await biztrackDb().rpc("create_invitation", {
    p_business: businessId,
    p_email: normalizedEmail,
    p_role: roleId,
    p_token_hash: tokenHash,
    p_ttl: "7 days",
  });
  if (error) throw error;
  const inviteUrl = `${window.location.origin}/?invite=${token}`;
  const { error: emailError } = await supabase.auth.signInWithOtp({
    email: normalizedEmail,
    options: {
      emailRedirectTo: inviteUrl,
      shouldCreateUser: true,
    },
  });
  if (emailError) {
    await biztrackDb().rpc("revoke_invitation", { p_invitation: invitationId });
    throw emailError;
  }
  return { id: invitationId, email: normalizedEmail };
}

export async function acceptEmployeeInvitation(token) {
  if (!token || !/^[a-f0-9]{64}$/i.test(token)) throw new Error("Invalid invitation link.");
  const tokenHash = await sha256Hex(token.toLowerCase());
  const { data, error } = await biztrackDb().rpc("accept_invitation", { p_token_hash: tokenHash });
  if (error) throw error;
  return data;
}

