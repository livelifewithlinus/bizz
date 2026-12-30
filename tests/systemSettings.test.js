import test from "node:test";
import assert from "node:assert/strict";
import {
  DEFAULT_BRAND,
  DEFAULT_FEATURES,
  DEFAULT_THEME,
  THEME_PRESETS,
  normalizeSystemSettings,
  settingsToPayload,
} from "../src/lib/systemSettings.js";
import { normalizePosProduct, normalizeProductImageUrl, productImageFor } from "../src/lib/posStore.js";

test("system settings fall back to the default brand, palette and features", () => {
  const settings = normalizeSystemSettings(null);
  assert.deepEqual(settings.brand, DEFAULT_BRAND);
  assert.deepEqual(settings.theme, DEFAULT_THEME);
  assert.deepEqual(settings.features, DEFAULT_FEATURES);
});

test("system settings keep valid developer values and reject invalid ones", () => {
  const settings = normalizeSystemSettings({
    brand: { app_name: "  Cremoza  ", tagline: "", pos_footer: "Saved on this device." },
    theme: { primary: "#AA3300", accent: "not-a-colour", canvas: "#12345", sidebar: null },
    features: { pos: false, mpesa: "no", unknown: true },
  });
  assert.equal(settings.brand.app_name, "Cremoza");
  assert.equal(settings.brand.tagline, DEFAULT_BRAND.tagline);
  assert.equal(settings.brand.pos_footer, "Saved on this device.");
  assert.equal(settings.theme.primary, "#aa3300");
  assert.equal(settings.theme.accent, DEFAULT_THEME.accent);
  assert.equal(settings.theme.canvas, DEFAULT_THEME.canvas);
  assert.equal(settings.theme.sidebar, DEFAULT_THEME.sidebar);
  assert.equal(settings.features.pos, false);
  assert.equal(settings.features.mpesa, DEFAULT_FEATURES.mpesa);
  assert.equal("unknown" in settings.features, false);
});

test("system settings payload only carries whitelisted keys", () => {
  const payload = settingsToPayload({
    brand: { app_name: "BizTrack", injected: "<script>" },
    theme: { primary: "#112233", injected: "#000000" },
    features: { pos: true, injected: true },
    extra: { anything: true },
  });
  assert.deepEqual(Object.keys(payload).sort(), ["brand", "features", "theme"]);
  assert.equal("injected" in payload.brand, false);
  assert.equal("injected" in payload.theme, false);
  assert.equal("injected" in payload.features, false);
});

test("every colour preset is a complete valid palette", () => {
  for (const preset of THEME_PRESETS) {
    assert.deepEqual(Object.keys(preset.theme).sort(), Object.keys(DEFAULT_THEME).sort(), preset.id);
    for (const value of Object.values(preset.theme)) {
      assert.match(value, /^#[0-9a-f]{6}$/);
    }
  }
});

test("uploaded product pictures win over category artwork", () => {
  const uploaded = "https://project.supabase.co/storage/v1/object/public/product-images/b/p-1.jpg";
  assert.equal(productImageFor({ name: "Iced Latte", category: "Drinks", imageUrl: uploaded }), uploaded);
  assert.equal(productImageFor({ name: "Iced Latte", category: "Drinks", imageUrl: "javascript:alert(1)" }), "/pos/coffee.webp");
  assert.equal(productImageFor({ name: "Mystery Item", category: null }), "/pos/general.webp");
  assert.equal(normalizeProductImageUrl(" http://insecure.example/x.jpg "), null);
  assert.equal(normalizeProductImageUrl(uploaded), uploaded);
});

test("normalizing a POS product carries its picture URL", () => {
  const product = normalizePosProduct({
    id: "p1",
    name: "Tea",
    selling_price: 80,
    image_url: "https://cdn.example.com/tea.webp",
  });
  assert.equal(product.imageUrl, "https://cdn.example.com/tea.webp");
  assert.equal(productImageFor(product), "https://cdn.example.com/tea.webp");
  assert.equal(normalizePosProduct({ id: "p2", name: "Tea", image_url: "bad" }).imageUrl, null);
});
