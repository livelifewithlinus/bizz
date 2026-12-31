import { createClient } from "@supabase/supabase-js";

const url = import.meta.env.VITE_SUPABASE_URL || import.meta.env.NEXT_PUBLIC_SUPABASE_URL;
const key =
  import.meta.env.VITE_SUPABASE_PUBLISHABLE_KEY ||
  import.meta.env.NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY ||
  import.meta.env.NEXT_PUBLIC_SUPABASE_ANON_KEY;

export const supabaseConfigured = Boolean(url && key);
export const supabase = supabaseConfigured
  ? createClient(url, key, {
      auth: { persistSession: true, autoRefreshToken: true, detectSessionInUrl: true },
      db: { schema: "biztrack" },
    })
  : null;

const FALLBACK_APP_URL = "https://bizz-green.vercel.app";
const PREVIEW_ORIGIN = /\.v0\.(app|build)$|\.vusercontent\.net$|\.vercel\.run$|^bizz(?:-git)?-[a-z0-9]+-livelifewithlinus-projects\.vercel\.app$/i;

// Email links must point at the live app, never at a preview or local origin.
export function appOrigin() {
  const configured = import.meta.env.VITE_APP_URL;
  if (configured) return configured.replace(/\/+$/, "");
  const { hostname, origin } = window.location;
  const preview = hostname === "localhost" || hostname === "127.0.0.1" || PREVIEW_ORIGIN.test(hostname);
  return preview ? FALLBACK_APP_URL : origin;
}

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

export async function getMyWorkspaceAccess(businessId) {
  const { data, error } = await biztrackDb().rpc("my_workspace_access", { p_business: businessId });
  if (error) throw error;
  const row = Array.isArray(data) ? data[0] : data;
  return {
    isOwner: Boolean(row?.is_owner),
    status: row?.membership_status || "none",
    roleNames: row?.role_names || [],
    permissions: row?.permissions || [],
  };
}

export async function signIn(email, password) {
  const { data, error } = await supabase.auth.signInWithPassword({ email: email.trim().toLowerCase(), password });
  if (error) {
    // Never reveal whether an address exists; both cases are the same failure.
    if (/invalid login credentials/i.test(error.message || "")) throw new Error("Incorrect email or password.");
    throw error;
  }
  return data;
}

export async function getMyPlatformRole() {
  const { data, error } = await biztrackDb().rpc("my_platform_role");
  if (error) throw error;
  const rows = Array.isArray(data) ? data : data ? [data] : [];
  const active = rows.find(row => row.role_code === "DEVELOPER" && row.status === "active");
  return active ? "DEVELOPER" : null;
}

export async function getSystemSettings() {
  const { data, error } = await biztrackDb().rpc("get_system_settings");
  if (error) throw error;
  return data || {};
}

export async function saveSystemSettings(settings) {
  const { data, error } = await biztrackDb().rpc("developer_save_system_settings", { p_settings: settings });
  if (error) throw error;
  return data || {};
}

export async function updateWorkspaceDetails(businessId, name, currencyCode) {
  const { data, error } = await biztrackDb().rpc("update_workspace_details", {
    p_business: businessId,
    p_name: name,
    p_currency: currencyCode,
  });
  if (error) throw error;
  return data;
}

export async function listDeveloperWorkspaces() {
  const { data, error } = await biztrackDb().rpc("developer_list_workspaces");
  if (error) throw error;
  return data || [];
}

export async function developerUpdateWorkspace(businessId, name, currencyCode) {
  const { data, error } = await biztrackDb().rpc("developer_update_workspace", {
    p_business: businessId,
    p_name: name,
    p_currency: currencyCode,
  });
  if (error) throw error;
  return data;
}

export const PRODUCT_IMAGE_BUCKET = "product-images";
export const PRODUCT_IMAGE_MAX_BYTES = 2 * 1024 * 1024;
const PRODUCT_IMAGE_TYPES = { "image/jpeg": "jpg", "image/png": "png", "image/webp": "webp" };

export function validateProductImage(file) {
  if (!file) return "Choose a picture first.";
  if (!PRODUCT_IMAGE_TYPES[file.type]) return "Use a JPG, PNG or WebP picture.";
  if (file.size > PRODUCT_IMAGE_MAX_BYTES) return "Pictures must be 2 MB or smaller.";
  return "";
}

export async function uploadProductImage(businessId, productId, file) {
  const problem = validateProductImage(file);
  if (problem) throw new Error(problem);
  if (!supabaseConfigured) throw new Error("Connect the cloud workspace to upload product pictures.");
  const extension = PRODUCT_IMAGE_TYPES[file.type];
  const path = `${businessId}/${productId}-${Date.now()}.${extension}`;
  const { error } = await supabase.storage.from(PRODUCT_IMAGE_BUCKET).upload(path, file, {
    contentType: file.type,
    cacheControl: "31536000",
    upsert: false,
  });
  if (error) throw error;
  const { data } = supabase.storage.from(PRODUCT_IMAGE_BUCKET).getPublicUrl(path);
  return data.publicUrl;
}

export async function removeProductImageByUrl(url) {
  if (!supabaseConfigured || !url) return;
  const marker = `/storage/v1/object/public/${PRODUCT_IMAGE_BUCKET}/`;
  const index = url.indexOf(marker);
  if (index === -1) return;
  const path = decodeURIComponent(url.slice(index + marker.length).split("?")[0]);
  if (!path || path.includes("..")) return;
  await supabase.storage.from(PRODUCT_IMAGE_BUCKET).remove([path]);
}

export async function sendStaffLoginLink(email) {
  const normalizedEmail = email.trim().toLowerCase();
  if (!normalizedEmail) throw new Error("Enter your invited email address.");
  const { error } = await supabase.auth.signInWithOtp({
    email: normalizedEmail,
    options: {
      emailRedirectTo: appOrigin(),
      shouldCreateUser: false,
    },
  });
  if (error) throw error;
}

export async function signUp(email, password, fullName) {
  const { data, error } = await supabase.auth.signUp({
    email,
    password,
    options: { data: { full_name: fullName }, emailRedirectTo: appOrigin() },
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
  const inviteUrl = `${appOrigin()}/?invite=${token}`;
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
  return { id: invitationId, email: normalizedEmail, inviteUrl };
}

export async function acceptEmployeeInvitation(token) {
  if (!token || !/^[a-f0-9]{64}$/i.test(token)) throw new Error("Invalid invitation link.");
  const tokenHash = await sha256Hex(token.toLowerCase());
  const { data, error } = await biztrackDb().rpc("accept_invitation", { p_token_hash: tokenHash });
  if (error) throw error;
  return data;
}

export async function getWorkspaceTeam(businessId, ownerView = true) {
  const db = biztrackDb();
  const rolesQuery = db.from("roles").select("id,name,is_archived,is_core,is_default").eq("business_id", businessId).eq("is_archived", false).order("name");
  if (!ownerView) {
    const [{ data: teamRows, error: teamError }, { data: roles, error: rolesError }] = await Promise.all([
      db.rpc("list_workspace_team", { p_business: businessId }),
      rolesQuery,
    ]);
    if (teamError) throw teamError;
    if (rolesError) throw rolesError;
    return {
      members: (teamRows || []).map(row => ({
        id: row.membership_id, user_id: row.user_id, status: row.status, joined_at: row.joined_at,
        profile: { full_name: row.full_name },
        role: { name: row.role_names?.[0] || "" },
        roleNames: row.role_names || [], roleIds: [], canReadAll: false,
      })),
      roles: sortRoles(roles || []),
    };
  }
  const [{ data: memberships, error: membershipError }, { data: roles, error: rolesError }] = await Promise.all([
    db.from("memberships").select("id,user_id,role_id,status,joined_at").eq("business_id", businessId).order("joined_at", { ascending: true }),
    rolesQuery,
  ]);
  if (membershipError) throw membershipError;
  if (rolesError) throw rolesError;
  const ids = (memberships || []).map(m => m.user_id);
  const membershipIds = (memberships || []).map(m => m.id);
  const [{ data: profiles, error: profilesError }, { data: overrides, error: overridesError }, { data: permissions, error: permissionsError }] = await Promise.all([
    ids.length ? db.from("profiles").select("id,full_name").in("id", ids) : Promise.resolve({ data: [], error: null }),
    membershipIds.length ? db.from("member_permissions").select("membership_id,permission_id,granted").in("membership_id", membershipIds) : Promise.resolve({ data: [], error: null }),
    db.from("permissions").select("id,permission_key"),
  ]);
  if (profilesError) throw profilesError;
  if (overridesError) throw overridesError;
  if (permissionsError) throw permissionsError;
  const profileMap = new Map((profiles || []).map(p => [p.id, p]));
  const roleMap = new Map((roles || []).map(r => [r.id, r]));
  const permissionMap = new Map((permissions || []).map(p => [p.id, p.permission_key]));
  const overrideMap = new Map((overrides || []).map(p => [p.membership_id + ":" + permissionMap.get(p.permission_id), p.granted]));
  const { data: memberRoleLinks, error: memberRoleError } = membershipIds.length
    ? await db.from("member_roles").select("membership_id,role_id").in("membership_id", membershipIds)
    : { data: [], error: null };
  if (memberRoleError) throw memberRoleError;
  const memberRoleMap = new Map();
  for (const link of memberRoleLinks || []) {
    const current = memberRoleMap.get(link.membership_id) || [];
    current.push(link.role_id);
    memberRoleMap.set(link.membership_id, current);
  }
  return {
    members: (memberships || []).map(m => {
      const assignedIds = memberRoleMap.get(m.id) || [m.role_id];
      return { ...m, profile: profileMap.get(m.user_id), role: roleMap.get(m.role_id),
        roleNames: assignedIds.map(id => roleMap.get(id)?.name).filter(Boolean),
        roleIds: assignedIds, canReadAll: overrideMap.get(m.id + ":entries.read_all") === true };
    }),
    roles: sortRoles(roles || []),
  };
}

function sortRoles(roles) {
  return [...roles].sort((a,b) => (Number(b.is_core) - Number(a.is_core)) || a.name.localeCompare(b.name));
}

export async function setStaffPassword(businessId, membershipId, password) {
  if (!supabase) throw new Error("Cloud sync is not configured. Add the BizTrack Supabase environment variables.");
  const { data, error } = await supabase.functions.invoke("admin-set-staff-password", {
    body: { businessId, membershipId, password },
  });
  if (error) {
    let message = "The password could not be changed. Please try again.";
    try {
      const detail = await error.context?.json?.();
      if (detail?.error) message = detail.error;
    } catch {
      // Keep the generic message when the function returned no readable error body.
    }
    throw new Error(message);
  }
  return data;
}

export async function setEmployeeStatus(businessId, membershipId, status) {
  const { error } = await biztrackDb().rpc("set_member_status", {
    p_business: businessId,
    p_membership: membershipId,
    p_status: status,
  });
  if (error) throw error;
}

export async function setEmployeePermission(businessId, membershipId, permission, granted) {
  const { error } = await biztrackDb().rpc("set_member_permission", {
    p_business: businessId,
    p_membership: membershipId,
    p_permission: permission,
    p_granted: granted,
  });
  if (error) throw error;
}
