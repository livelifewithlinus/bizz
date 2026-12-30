// System appearance: brand copy, colour palette and feature switches that the
// platform Developer edits from the System Studio. Values are persisted in
// biztrack.system_settings and applied live as CSS custom properties.

export const DEFAULT_THEME = {
  primary: "#1d6848",
  primary_strong: "#155239",
  sidebar: "#10251d",
  accent: "#c6f36a",
  canvas: "#f3f5f2",
  surface: "#ffffff",
  ink: "#13241c",
  muted: "#5e6f66",
  line: "#e2e8e2",
};

export const DEFAULT_BRAND = {
  app_name: "BizTrack",
  tagline: "Point of sale",
  pos_footer: "Sales are saved on this device first, then synced to your workspace.",
};

export const DEFAULT_FEATURES = {
  pos: true,
  mpesa: true,
};

export const FEATURE_FIELDS = [
  { key: "pos", label: "Point of Sale", hint: "The tap-to-sell till for Salesperson accounts." },
  { key: "mpesa", label: "M-Pesa payments", hint: "Offer M-Pesa as a payment method at checkout. Cash stays available." },
];

export const THEME_COLOR_FIELDS = [
  { key: "primary", label: "Primary", hint: "Buttons, links and active states" },
  { key: "primary_strong", label: "Primary deep", hint: "Pressed and hover states" },
  { key: "sidebar", label: "Sidebar", hint: "Navigation rail and dark headers" },
  { key: "accent", label: "Accent", hint: "Brand mark and highlights" },
  { key: "canvas", label: "Canvas", hint: "Page background" },
  { key: "surface", label: "Surface", hint: "Cards and panels" },
  { key: "ink", label: "Ink", hint: "Main text colour" },
  { key: "muted", label: "Muted", hint: "Secondary text" },
  { key: "line", label: "Line", hint: "Borders and dividers" },
];

export const THEME_PRESETS = [
  { id: "cremoza", name: "Cremoza green", theme: { ...DEFAULT_THEME } },
  {
    id: "ocean",
    name: "Ocean",
    theme: {
      primary: "#1d4f8a",
      primary_strong: "#17406f",
      sidebar: "#0f2136",
      accent: "#7dd3fc",
      canvas: "#f2f5f8",
      surface: "#ffffff",
      ink: "#12202d",
      muted: "#5c6b7a",
      line: "#e0e6ec",
    },
  },
  {
    id: "ember",
    name: "Ember",
    theme: {
      primary: "#b45309",
      primary_strong: "#92400e",
      sidebar: "#2a1c0f",
      accent: "#fbbf24",
      canvas: "#f7f4ef",
      surface: "#ffffff",
      ink: "#231a10",
      muted: "#6f6457",
      line: "#eae3d8",
    },
  },
  {
    id: "graphite",
    name: "Graphite",
    theme: {
      primary: "#334155",
      primary_strong: "#1e293b",
      sidebar: "#0f172a",
      accent: "#cbd5e1",
      canvas: "#f4f5f7",
      surface: "#ffffff",
      ink: "#141b26",
      muted: "#5d6674",
      line: "#e2e5ea",
    },
  },
];

export const HEX_COLOR = /^#[0-9a-fA-F]{6}$/;

function cleanText(value, fallback, maxLength) {
  if (typeof value !== "string") return fallback;
  const trimmed = value.trim();
  if (!trimmed) return fallback;
  return trimmed.slice(0, maxLength);
}

export function normalizeSystemSettings(raw) {
  const source = raw && typeof raw === "object" ? raw : {};
  const rawBrand = source.brand && typeof source.brand === "object" ? source.brand : {};
  const rawTheme = source.theme && typeof source.theme === "object" ? source.theme : {};
  const rawFeatures = source.features && typeof source.features === "object" ? source.features : {};

  const theme = {};
  for (const key of Object.keys(DEFAULT_THEME)) {
    const value = typeof rawTheme[key] === "string" ? rawTheme[key].trim() : "";
    theme[key] = HEX_COLOR.test(value) ? value.toLowerCase() : DEFAULT_THEME[key];
  }

  const features = {};
  for (const key of Object.keys(DEFAULT_FEATURES)) {
    features[key] = typeof rawFeatures[key] === "boolean" ? rawFeatures[key] : DEFAULT_FEATURES[key];
  }

  return {
    brand: {
      app_name: cleanText(rawBrand.app_name, DEFAULT_BRAND.app_name, 40),
      tagline: cleanText(rawBrand.tagline, DEFAULT_BRAND.tagline, 90),
      pos_footer: cleanText(rawBrand.pos_footer, DEFAULT_BRAND.pos_footer, 160),
    },
    theme,
    features,
  };
}

const CSS_VARIABLES = {
  primary: "--bt-primary",
  primary_strong: "--bt-primary-strong",
  sidebar: "--bt-sidebar",
  accent: "--bt-accent",
  canvas: "--bt-canvas",
  surface: "--bt-surface",
  ink: "--bt-ink",
  muted: "--bt-muted",
  line: "--bt-line",
};

export function applySystemTheme(rawSettings) {
  if (typeof document === "undefined") return;
  const settings = normalizeSystemSettings(rawSettings);
  const root = document.documentElement;
  for (const [key, cssVar] of Object.entries(CSS_VARIABLES)) {
    root.style.setProperty(cssVar, settings.theme[key]);
  }
  const meta = document.querySelector('meta[name="theme-color"]');
  if (meta) meta.setAttribute("content", settings.theme.sidebar);
}

export function settingsToPayload(settings) {
  const clean = normalizeSystemSettings(settings);
  return { brand: clean.brand, theme: clean.theme, features: clean.features };
}
