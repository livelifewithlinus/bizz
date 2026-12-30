import React, { useEffect, useState } from "react";
import { Check, Loader2, Save, ShieldCheck } from "lucide-react";
import { updateWorkspaceDetails } from "./lib/supabase.js";

const CURRENCIES = [
  ["KES", "KES — Kenyan Shilling"],
  ["USD", "USD — US Dollar"],
  ["GBP", "GBP — Pound Sterling"],
  ["EUR", "EUR — Euro"],
  ["NGN", "NGN — Nigerian Naira"],
  ["ZAR", "ZAR — South African Rand"],
  ["TZS", "TZS — Tanzanian Shilling"],
  ["UGX", "UGX — Ugandan Shilling"],
  ["RWF", "RWF — Rwandan Franc"],
  ["EGP", "EGP — Egyptian Pound"],
  ["INR", "INR — Indian Rupee"],
  ["AED", "AED — UAE Dirham"],
  ["CAD", "CAD — Canadian Dollar"],
  ["AUD", "AUD — Australian Dollar"],
];

export default function WorkspaceSettings({
  localMode,
  workspaceId,
  businessName,
  currency,
  isOwner,
  canManageSettings,
  inventoryEnabled,
  onToggleInventory,
  onSaved,
  onClearLocal,
  error,
}) {
  const canEdit = isOwner || canManageSettings;
  const [name, setName] = useState(businessName || "");
  const [currencyDraft, setCurrencyDraft] = useState(currency || "KES");
  const [saving, setSaving] = useState(false);
  const [saved, setSaved] = useState(false);
  const [formError, setFormError] = useState("");

  useEffect(() => {
    setName(businessName || "");
    setCurrencyDraft(currency || "KES");
    setSaved(false);
  }, [businessName, currency, workspaceId]);

  const currencyOptions = CURRENCIES.some(([code]) => code === currencyDraft)
    ? CURRENCIES
    : [[currencyDraft, currencyDraft], ...CURRENCIES];
  const dirty = name.trim() !== (businessName || "") || currencyDraft !== (currency || "KES");

  async function saveDetails(event) {
    event.preventDefault();
    if (!canEdit || saving) return;
    setFormError("");
    const cleanName = name.trim();
    if (!cleanName) {
      setFormError("Enter a workspace name.");
      return;
    }
    setSaving(true);
    setSaved(false);
    try {
      if (localMode) {
        onSaved({ name: cleanName, currency_code: currencyDraft });
      } else {
        if (!workspaceId) throw new Error("Open a workspace before saving its details.");
        const result = await updateWorkspaceDetails(workspaceId, cleanName, currencyDraft);
        onSaved({ name: result?.name || cleanName, currency_code: result?.currency_code || currencyDraft });
      }
      setSaved(true);
      window.setTimeout(() => setSaved(false), 2400);
    } catch (saveError) {
      setFormError(saveError?.message || "Workspace details could not be saved.");
    } finally {
      setSaving(false);
    }
  }

  return (
    <div className="ws-settings">
      <form className="panel settings-panel" onSubmit={saveDetails}>
        <div className="ws-section-head">
          <div>
            <div className="eyebrow">BUSINESS DETAILS</div>
            <h2>Workspace profile</h2>
            <p>This name and currency appear on your workspace, the POS header and every report total.</p>
          </div>
        </div>
        <div className="setting-row">
          <div>
            <b>Business name</b>
            <p>{canEdit ? "Shown across the workspace and the point of sale." : "Only the Owner can change this."}</p>
          </div>
          <input
            aria-label="Business name"
            value={name}
            onChange={(event) => setName(event.target.value)}
            maxLength={120}
            disabled={!canEdit || saving}
          />
        </div>
        <div className="setting-row">
          <div>
            <b>Display currency</b>
            <p>Used for product prices, totals and entry amounts.</p>
          </div>
          <select
            aria-label="Display currency"
            value={currencyDraft}
            onChange={(event) => setCurrencyDraft(event.target.value)}
            disabled={!canEdit || saving}
          >
            {currencyOptions.map(([code, label]) => (
              <option value={code} key={code}>
                {label}
              </option>
            ))}
          </select>
        </div>
        {(formError || error) && (
          <p className="form-error" role="alert">
            {formError || error}
          </p>
        )}
        {canEdit && (
          <div className="ws-save-row">
            <button className="primary submit-btn" type="submit" disabled={!dirty || saving}>
              {saving ? <Loader2 size={16} className="ws-spin" aria-hidden="true" /> : <Save size={16} aria-hidden="true" />}
              {saving ? "Saving…" : "Save details"}
            </button>
            {saved && (
              <span className="ws-saved" role="status">
                <Check size={16} aria-hidden="true" /> Saved
              </span>
            )}
          </div>
        )}
      </form>

      <div className="panel settings-panel">
        <div className="setting-row">
          <div>
            <b>Inventory module</b>
            <p>Optional stock tracking module for registered products.</p>
          </div>
          {isOwner ? (
            <button className="subtle-btn" type="button" onClick={() => onToggleInventory(!inventoryEnabled)}>
              {inventoryEnabled ? "Enabled" : "Disabled"}
            </button>
          ) : (
            <span>{inventoryEnabled ? "Enabled" : "Disabled"}</span>
          )}
        </div>
        <div className="notice">
          <ShieldCheck size={18} aria-hidden="true" />
          <div>
            <b>{localMode ? "Local-first preview" : "Cloud workspace"}</b>
            <p>
              {localMode
                ? "This version stores records in this browser on this device. It does not provide accounts, employee invitations, shared workspaces or cloud synchronization. Do not use it as the sole copy of important business records."
                : "Business entries are stored in your isolated BizTrack workspace. Product pictures are uploaded to a private workspace folder in secure storage. Invitation links are one-time and expire after seven days."}
            </p>
          </div>
        </div>
        {localMode && (
          <button className="danger-btn" type="button" onClick={onClearLocal}>
            Clear local entries
          </button>
        )}
      </div>
    </div>
  );
}
