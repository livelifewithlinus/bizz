import { defineConfig } from "vite";

// Expose only public, client-safe prefixes so the app can use either the
// VITE_* or NEXT_PUBLIC_* Supabase variable names.
export default defineConfig({
  envPrefix: ["VITE_", "NEXT_PUBLIC_"],
});
