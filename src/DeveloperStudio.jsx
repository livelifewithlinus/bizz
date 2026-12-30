import React, { useEffect, useMemo, useState } from "react";
import {
  Activity,
  AlertCircle,
  Building2,
  Check,
  Loader2,
  LogOut,
  Palette,
  RotateCcw,
  Save,
  SlidersHorizontal,
  Store,
} from "lucide-react";
import {
  DEFAULT_THEME,
  FEATURE_FIELDS,
  HEX_COLOR,
  THEME_COLOR_FIELDS,
  THEME_PRESETS,
  applySystemTheme,
  normalizeSystemSettings,
  settingsToPayload,
} from "./lib/systemSettings.js";
import { developerUpdateWorkspace, listDeveloperWorkspaces, saveSystemSettings } from "./lib/supabase.js";
import "./system-console.css";

const CURRENCY_CODES = ["KES", "USD", "GBP", "EUR", "NGN", "ZAR", "TZS", "UGX", "RWF", "EGP", "INR", "AED", "CAD", "AUD"];

const SECTIONS = [
  ["appearance", "Appearance", Palette],
  ["features", "Features", SlidersHorizontal],
  ["workspaces", "Workspaces", Building2],
];

function payloadKey(value) {
  return JSON.stringify(settingsToPayload(value));
}

export default function DeveloperStudio({ user, settings, onSettingsSaved, onSignOut }) {
  const savedSettings = useMemo(() => normalizeSystemSettings(settings), [settings]);
  const [draft, setDraft] = useState(savedSettings);
  const [hexInputs, setHexInputs] = useState({});
  const [section, setSection] = useState("appearance");
  const [saving, setSaving] = useState(false);
  const [message, setMessage] = useState(null);
  const [workspaces, setWorkspaces] = useState([]);
  const [workspaceDrafts, setWorkspaceDrafts] = useState({});
  const [workspacesLoading, setWorkspacesLoading] = useState(true);
  const [workspaceSavingId, setWorkspaceSavingId] = useState("");
  const [workspaceMessage, setWorkspaceMessage] = useState(null);

  const dirty = payloadKey(draft) !== payloadKey(savedSettings);

  // Live preview: every edit recolours the whole app (and this studio) at once.
  useEffect(() => {
    applySystemTheme(draft);
    return () => applySystemTheme(savedSettings);
  }, [draft, savedSettings]);

  useEffect(() => {
    let alive = true;
    setWorkspacesLoading(true);
    listDeveloperWorkspaces()
      .then((rows) => {
        if (!alive) return;
        setWorkspaces(rows || []);
        setWorkspaceDrafts(
          Object.fromEntries((rows || []).map((row) => [row.id, { name: row.name, currency: row.currency_code }]))
        );
      })
      .catch((error) => {
        if (alive) setWorkspaceMessage({ tone: "error", text: error?.message || "Workspaces could not be loaded." });
      })
      .finally(() => {
        if (alive) setWorkspacesLoading(false);
      });
    return () => {
      alive = false;
    };
  }, []);

  function updateBrand(key, value) {
    setDraft((previous) => ({ ...previous, brand: { ...previous.brand, [key]: value } }));
  }

  function updateColor(key, value) {
    const clean = String(value || "").trim().toLowerCase();
    if (!HEX_COLOR.test(clean)) return false;
    setDraft((previous) => ({ ...previous, theme: { ...previous.theme, [key]: clean } }));
    return true;
  }

  function handleHexInput(key, value) {
    const raw = value.startsWith("#") ? value : `#${value}`;
    setHexInputs((previous) => ({ ...previous, [key]: raw.slice(0, 7) }));
    if (HEX_COLOR.test(raw)) updateColor(key, raw);
  }

  function commitHexInput(key) {
    setHexInputs((previous) => {
      if (!(key in previous)) return previous;
      const next = { ...previous };
      delete next[key];
      return next;
    });
  }

  function applyPreset(preset) {
    setDraft((previous) => ({ ...previous, theme: { ...preset.theme } }));
    setHexInputs({});
  }

  function updateFeature(key, value) {
    setDraft((previous) => ({ ...previous, features: { ...previous.features, [key]: value } }));
  }

  function resetToDefaults() {
    setDraft((previous) => ({
      brand: normalizeSystemSettings(null).brand,
      theme: { ...DEFAULT_THEME },
      features: previous.features,
    }));
    setHexInputs({});
    setMessage(null);
  }

  function discardChanges() {
    setDraft(savedSettings);
    setHexInputs({});
    setMessage(null);
  }

  async function saveAppearance() {
    if (saving) return;
    setSaving(true);
    setMessage(null);
    try {
      const saved = await saveSystemSettings(settingsToPayload(draft));
      const next = normalizeSystemSettings(saved);
      setDraft(next);
      setHexInputs({});
      onSettingsSaved(next);
      setMessage({ tone: "ok", text: "Saved. Every workspace now uses the new brand, colours and features." });
    } catch (error) {
      setMessage({ tone: "error", text: error?.message || "System settings could not be saved." });
    } finally {
      setSaving(false);
    }
  }

  function updateWorkspaceDraft(id, patch) {
    setWorkspaceDrafts((previous) => ({ ...previous, [id]: { ...(previous[id] || {}), ...patch } }));
  }

  async function saveWorkspace(workspace) {
    const wsDraft = workspaceDrafts[workspace.id] || { name: workspace.name, currency: workspace.currency_code };
    setWorkspaceSavingId(workspace.id);
    setWorkspaceMessage(null);
    try {
      const result = await developerUpdateWorkspace(workspace.id, wsDraft.name, wsDraft.currency);
      setWorkspaces((previous) =>
        previous.map((row) =>
          row.id === workspace.id ? { ...row, name: result?.name || wsDraft.name, currency_code: result?.currency_code || wsDraft.currency } : row
        )
      );
      setWorkspaceDrafts((previous) => ({
        ...previous,
        [workspace.id]: { name: result?.name || wsDraft.name, currency: result?.currency_code || wsDraft.currency },
      }));
      setWorkspaceMessage({ tone: "ok", text: `${result?.name || wsDraft.name} was updated.` });
    } catch (error) {
      setWorkspaceMessage({ tone: "error", text: error?.message || "The workspace could not be updated." });
    } finally {
      setWorkspaceSavingId("");
    }
  }

  const appName = draft.brand.app_name || "BizTrack";

  return (
    <div className="studio-root">
      <aside className="studio-rail">
        <div className="studio-brand">
          <span className="studio-brandmark" aria-hidden="true">
            <Activity size={20} strokeWidth={2.4} />
          </span>
          <div>
            <b>{appName}</b>
            <small>System Studio</small>
          </div>
        </div>

        <nav className="studio-nav" aria-label="System Studio sections">
          <span className="studio-nav-label">System</span>
          {SECTIONS.map(([id, label, Icon]) => (
            <button
              key={id}
              type="button"
              className={section === id ? "is-active" : ""}
              aria-current={section === id ? "page" : undefined}
              onClick={() => setSection(id)}
            >
              <Icon size={17} aria-hidden="true" />
              {label}
            </button>
          ))}
        </nav>

        <div className="studio-rail-foot">
          <div>
            <small>Developer</small>
            <b>{user?.email || "Developer"}</b>
          </div>
          <button type="button" className="studio-signout" onClick={onSignOut}>
            <LogOut size={15} aria-hidden="true" />
            Sign out
          </button>
        </div>
      </aside>

      <main className="studio-main">
        <header className="studio-top">
          <div>
            <div className="studio-eyebrow">Developer console</div>
            <h1>System Studio</h1>
            <p>
              Change the brand, colours, features and workspace details for the whole system. Everything is saved to the
              database — no code changes and no redeploy needed.
            </p>
          </div>
          {section !== "workspaces" && (
            <div className="studio-actions">
              {dirty && (
                <span className="studio-unsaved">
                  <AlertCircle size={15} aria-hidden="true" />
                  Unsaved changes
                </span>
              )}
              <button type="button" className="studio-btn ghost" onClick={discardChanges} disabled={!dirty || saving}>
                Discard
              </button>
              <button type="button" className="studio-btn primary" onClick={saveAppearance} disabled={!dirty || saving}>
                {saving ? <Loader2 size={16} className="ws-spin" aria-hidden="true" /> : <Save size={16} aria-hidden="true" />}
                {saving ? "Saving…" : "Save changes"}
              </button>
            </div>
          )}
        </header>

        {message && section !== "workspaces" && (
          <div className={`studio-message ${message.tone}`} role="status">
            {message.tone === "ok" ? <Check size={16} aria-hidden="true" /> : <AlertCircle size={16} aria-hidden="true" />}
            {message.text}
          </div>
        )}

        <div className="studio-sections">
          {section === "appearance" && (
            <>
              <section className="studio-card" aria-labelledby="studio-brand-title">
                <div className="studio-card-head">
                  <div>
                    <h2 id="studio-brand-title">Brand copy</h2>
                    <p>Names shown on the sign-in screen, the workspace sidebar and the point-of-sale header.</p>
                  </div>
                  <button type="button" className="studio-btn ghost" onClick={resetToDefaults}>
                    <RotateCcw size={15} aria-hidden="true" />
                    Reset look to defaults
                  </button>
                </div>
                <div className="studio-fields">
                  <div className="studio-field">
                    <label htmlFor="studio-app-name">App name</label>
                    <input
                      id="studio-app-name"
                      type="text"
                      maxLength={40}
                      value={draft.brand.app_name}
                      onChange={(event) => updateBrand("app_name", event.target.value)}
                    />
                    <small>Up to 40 characters.</small>
                  </div>
                  <div className="studio-field">
                    <label htmlFor="studio-tagline">POS tagline</label>
                    <input
                      id="studio-tagline"
                      type="text"
                      maxLength={90}
                      value={draft.brand.tagline}
                      onChange={(event) => updateBrand("tagline", event.target.value)}
                    />
                    <small>Shown under the name in the till header.</small>
                  </div>
                  <div className="studio-field" style={{ gridColumn: "1 / -1" }}>
                    <label htmlFor="studio-footer">Point-of-sale footer note</label>
                    <input
                      id="studio-footer"
                      type="text"
                      maxLength={160}
                      value={draft.brand.pos_footer}
                      onChange={(event) => updateBrand("pos_footer", event.target.value)}
                    />
                    <small>One line under the product catalogue on the till.</small>
                  </div>
                </div>
              </section>

              <section className="studio-card" aria-labelledby="studio-palette-title">
                <div className="studio-card-head">
                  <div>
                    <h2 id="studio-palette-title">Colour palette</h2>
                    <p>Pick a preset or set each colour. Changes preview live across the app, then save to publish them.</p>
                  </div>
                </div>

                <div className="studio-presets" role="group" aria-label="Colour presets">
                  {THEME_PRESETS.map((preset) => {
                    const active = Object.entries(preset.theme).every(([key, value]) => draft.theme[key] === value);
                    return (
                      <button
                        key={preset.id}
                        type="button"
                        className={`studio-preset${active ? " is-active" : ""}`}
                        aria-pressed={active}
                        onClick={() => applyPreset(preset)}
                      >
                        <span className="studio-preset-chips" aria-hidden="true">
                          <i style={{ background: preset.theme.primary }} />
                          <i style={{ background: preset.theme.accent }} />
                          <i style={{ background: preset.theme.canvas }} />
                        </span>
                        {preset.name}
                      </button>
                    );
                  })}
                </div>

                <div className="studio-palette">
                  {THEME_COLOR_FIELDS.map((field) => {
                    const value = draft.theme[field.key];
                    const textValue = hexInputs[field.key] ?? value;
                    const invalid = !HEX_COLOR.test(textValue);
                    const inputId = `studio-color-${field.key}`;
                    return (
                      <div className="studio-color" key={field.key}>
                        <input
                          type="color"
                          aria-label={`${field.label} colour picker`}
                          value={value}
                          onChange={(event) => {
                            updateColor(field.key, event.target.value);
                            setHexInputs((previous) => {
                              if (!(field.key in previous)) return previous;
                              const next = { ...previous };
                              delete next[field.key];
                              return next;
                            });
                          }}
                        />
                        <span className="studio-color-copy">
                          <b>{field.label}</b>
                          <small>{field.hint}</small>
                        </span>
                        <input
                          id={inputId}
                          className="studio-color-hex"
                          type="text"
                          aria-label={`${field.label} hex value`}
                          aria-invalid={invalid}
                          spellCheck="false"
                          maxLength={7}
                          value={textValue}
                          onChange={(event) => handleHexInput(field.key, event.target.value)}
                          onBlur={() => commitHexInput(field.key)}
                        />
                      </div>
                    );
                  })}
                </div>

                <div className="studio-preview" aria-label="Live preview">
                  <div className="studio-preview-tile">
                    <img src="/pos/coffee.webp" alt="" width="240" height="104" />
                    <span>
                      <small>Drinks</small>
                      <b>Iced Latte</b>
                      <em>KES 280 / cup</em>
                    </span>
                  </div>
                  <div className="studio-preview-copy">
                    <span className="studio-btn primary">
                      <Store size={15} aria-hidden="true" />
                      Charge KES 280
                    </span>
                    <small>
                      Sample till button with your current primary colour. The footer reads: &ldquo;{draft.brand.pos_footer}&rdquo;
                    </small>
                  </div>
                </div>
              </section>
            </>
          )}

          {section === "features" && (
            <section className="studio-card" aria-labelledby="studio-features-title">
              <div className="studio-card-head">
                <div>
                  <h2 id="studio-features-title">Feature switches</h2>
                  <p>Turn whole parts of the system on or off for every workspace. Changes take effect the next time a screen loads.</p>
                </div>
              </div>
              <div>
                {FEATURE_FIELDS.map((feature) => (
                  <div className="studio-toggle-row" key={feature.key}>
                    <div>
                      <b>{feature.label}</b>
                      <p>{feature.hint}</p>
                    </div>
                    <label className="studio-switch">
                      <input
                        type="checkbox"
                        aria-label={`${feature.label} enabled`}
                        checked={draft.features[feature.key] !== false}
                        onChange={(event) => updateFeature(feature.key, event.target.checked)}
                      />
                      <span className="studio-switch-track" aria-hidden="true">
                        <span className="studio-switch-thumb" />
                      </span>
                    </label>
                  </div>
                ))}
              </div>
            </section>
          )}

          {section === "workspaces" && (
            <section className="studio-card" aria-labelledby="studio-workspaces-title">
              <div className="studio-card-head">
                <div>
                  <h2 id="studio-workspaces-title">Workspaces</h2>
                  <p>Correct a business name or display currency. Financial records and staff stay managed inside each workspace by its Owner.</p>
                </div>
              </div>

              {workspaceMessage && (
                <div className={`studio-message ${workspaceMessage.tone}`} role="status" style={{ margin: "0 0 14px" }}>
                  {workspaceMessage.tone === "ok" ? <Check size={16} aria-hidden="true" /> : <AlertCircle size={16} aria-hidden="true" />}
                  {workspaceMessage.text}
                </div>
              )}

              {workspacesLoading ? (
                <div className="studio-empty" role="status">
                  Loading workspaces…
                </div>
              ) : workspaces.length === 0 ? (
                <div className="studio-empty">No workspaces have been created yet.</div>
              ) : (
                <div className="studio-workspace-list">
                  {workspaces.map((workspace) => {
                    const wsDraft = workspaceDrafts[workspace.id] || { name: workspace.name, currency: workspace.currency_code };
                    const wsDirty = wsDraft.name.trim() !== workspace.name || wsDraft.currency !== workspace.currency_code;
                    const busy = workspaceSavingId === workspace.id;
                    return (
                      <div className="studio-workspace" key={workspace.id}>
                        <div className="studio-workspace-meta">
                          <span className={`studio-badge is-${workspace.status}`}>{workspace.status}</span>
                          <span>
                            {workspace.member_count} active member{workspace.member_count === 1 ? "" : "s"}
                          </span>
                          <span>Created {new Date(workspace.created_at).toLocaleDateString("en-KE", { day: "numeric", month: "short", year: "numeric" })}</span>
                        </div>
                        <div className="studio-field">
                          <label htmlFor={`ws-name-${workspace.id}`}>Workspace name</label>
                          <input
                            id={`ws-name-${workspace.id}`}
                            type="text"
                            maxLength={120}
                            value={wsDraft.name}
                            disabled={busy}
                            onChange={(event) => updateWorkspaceDraft(workspace.id, { name: event.target.value })}
                          />
                        </div>
                        <div className="studio-field">
                          <label htmlFor={`ws-currency-${workspace.id}`}>Currency</label>
                          <select
                            id={`ws-currency-${workspace.id}`}
                            value={wsDraft.currency}
                            disabled={busy}
                            onChange={(event) => updateWorkspaceDraft(workspace.id, { currency: event.target.value })}
                          >
                            {CURRENCY_CODES.includes(wsDraft.currency) ? null : <option value={wsDraft.currency}>{wsDraft.currency}</option>}
                            {CURRENCY_CODES.map((code) => (
                              <option key={code} value={code}>
                                {code}
                              </option>
                            ))}
                          </select>
                        </div>
                        <button
                          type="button"
                          className="studio-btn primary"
                          disabled={!wsDirty || busy || !wsDraft.name.trim()}
                          onClick={() => saveWorkspace(workspace)}
                        >
                          {busy ? <Loader2 size={15} className="ws-spin" aria-hidden="true" /> : <Save size={15} aria-hidden="true" />}
                          {busy ? "Saving…" : "Save"}
                        </button>
                      </div>
                    );
                  })}
                </div>
              )}
            </section>
          )}
        </div>

        <p className="studio-footnote">
          Developer status is platform-level: it never grants access to workspace sales, expenses, cost or employee records.
          Every change here is written to the platform audit log.
        </p>
      </main>
    </div>
  );
}
