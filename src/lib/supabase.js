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
  const { data, error } = await supabase.auth.signInWithPassword({ email, password });
  if (error) throw error;
  return data;
}

export async function signUp(email, password, fullName) {
  const { data, error } = await supabase.auth.signUp({
    email,
    password,
    options: { data: { full_name: fullName } },
  });
  if (error) throw error;
  return data;
}
