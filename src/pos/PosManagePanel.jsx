import React, { useEffect, useRef, useState } from "react";
import { Check, ImagePlus, Loader2, Trash2, WifiOff, X } from "lucide-react";
import { formatPosMoney, normalizeProductImageUrl, productImageFor } from "../lib/posStore.js";
import { validateProductImage } from "../lib/supabase.js";

function draftFor(product) {
  return {
    name: product.name || "",
    sku: product.sku || "",
    unit: product.unit || "item",
    category: product.category || "",
    price: String(product.price ?? ""),
    isAvailable: product.isAvailable !== false,
    imageUrl: normalizeProductImageUrl(product.imageUrl),
  };
}

function isDirty(product, draft) {
  if (!draft) return false;
  return (
    draft.name.trim() !== (product.name || "") ||
    draft.sku.trim() !== (product.sku || "") ||
    draft.unit.trim() !== (product.unit || "item") ||
    draft.category.trim() !== (product.category || "") ||
    Number(draft.price) !== Number(product.price) ||
    draft.isAvailable !== (product.isAvailable !== false) ||
    (draft.imageUrl || null) !== (normalizeProductImageUrl(product.imageUrl) || null)
  );
}

export default function PosManagePanel({ open, onClose, products, currency, online, canUpload = true, onSave, onUploadImage }) {
  const [drafts, setDrafts] = useState({});
  const [errors, setErrors] = useState({});
  const [savingId, setSavingId] = useState("");
  const [uploadingId, setUploadingId] = useState("");
  const [savedId, setSavedId] = useState("");
  const savedTimerRef = useRef(null);
  const closeRef = useRef(onClose);
  closeRef.current = onClose;

  useEffect(() => {
    if (!open) return undefined;
    setDrafts(Object.fromEntries(products.map((product) => [product.id, draftFor(product)])));
    setErrors({});
    setSavedId("");
    const onKeyDown = (event) => {
      if (event.key === "Escape") closeRef.current();
    };
    document.addEventListener("keydown", onKeyDown);
    return () => {
      document.removeEventListener("keydown", onKeyDown);
      if (savedTimerRef.current) window.clearTimeout(savedTimerRef.current);
    };
    // Drafts are initialised when the panel opens; live product refreshes keep
    // the rows the Owner is currently editing.
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [open]);

  if (!open) return null;

  function updateDraft(productId, patch) {
    setDrafts((previous) => ({
      ...previous,
      [productId]: { ...(previous[productId] || {}), ...patch },
    }));
  }

  async function handleSave(product) {
    const draft = drafts[product.id] || draftFor(product);
    setErrors((previous) => ({ ...previous, [product.id]: "" }));
    setSavingId(product.id);
    setSavedId("");
    try {
      const saved = await onSave(product.id, {
        name: draft.name,
        sku: draft.sku,
        unit: draft.unit,
        category: draft.category,
        price: Number(draft.price),
        isAvailable: draft.isAvailable,
        imageUrl: draft.imageUrl,
      });
      if (saved) setDrafts((previous) => ({ ...previous, [product.id]: draftFor(saved) }));
      setSavedId(product.id);
      if (savedTimerRef.current) window.clearTimeout(savedTimerRef.current);
      savedTimerRef.current = window.setTimeout(() => setSavedId(""), 2400);
    } catch (error) {
      setErrors((previous) => ({
        ...previous,
        [product.id]: error?.message || "This change could not be saved.",
      }));
    } finally {
      setSavingId("");
    }
  }

  async function handlePicture(product, file) {
    if (!file) return;
    const problem = validateProductImage(file);
    if (problem) {
      setErrors((previous) => ({ ...previous, [product.id]: problem }));
      return;
    }
    setErrors((previous) => ({ ...previous, [product.id]: "" }));
    setUploadingId(product.id);
    try {
      const url = await onUploadImage(product.id, file);
      updateDraft(product.id, { imageUrl: normalizeProductImageUrl(url) });
    } catch (error) {
      setErrors((previous) => ({
        ...previous,
        [product.id]: error?.message || "The picture could not be uploaded.",
      }));
    } finally {
      setUploadingId("");
    }
  }

  return (
    <div
      className="pos-drawer-backdrop"
      onMouseDown={(event) => {
        if (event.target === event.currentTarget) onClose();
      }}
    >
      <aside className="pos-drawer pos-manage-drawer" role="dialog" aria-modal="true" aria-labelledby="pos-manage-title">
        <div className="pos-drawer-head">
          <div>
            <div className="pos-eyebrow">Catalogue</div>
            <h2 id="pos-manage-title">Products, pictures &amp; prices</h2>
          </div>
          <button type="button" className="pos-icon-btn" onClick={onClose} aria-label="Close catalogue settings">
            <X size={19} aria-hidden="true" />
          </button>
        </div>

        <p className="pos-drawer-intro">
          Upload a picture, then edit the name, price, unit and category for any product. Changes appear on the till as soon
          as you save.
        </p>

        {!online && (
          <div className="pos-banner" role="status">
            <WifiOff size={17} aria-hidden="true" />
            <div>
              <b>You&apos;re offline</b>
              <span>Connect to the internet to change products or upload pictures. The last saved catalogue is still available to sell.</span>
            </div>
          </div>
        )}

        <div className="pos-manage-list">
          {products.length === 0 ? (
            <div className="pos-drawer-empty">
              <b>No products in this catalogue</b>
              <p>Add products in the Inventory screen before setting availability or pictures.</p>
            </div>
          ) : (
            products.map((product) => {
              const draft = drafts[product.id] || draftFor(product);
              const dirty = isDirty(product, draft);
              const busy = savingId === product.id;
              const uploading = uploadingId === product.id;
              const disabled = !online || busy || uploading;
              const fieldId = (name) => `pos-manage-${name}-${product.id}`;
              const preview = productImageFor({ ...product, imageUrl: draft.imageUrl });
              return (
                <article className="pos-manage-row" key={product.id}>
                  <div className="pos-manage-media">
                    <img
                      className="pos-manage-thumb"
                      src={preview}
                      alt=""
                      width="72"
                      height="72"
                      loading="lazy"
                      onError={(event) => {
                        if (event.currentTarget.dataset.fallback) return;
                        event.currentTarget.dataset.fallback = "true";
                        event.currentTarget.src = "/pos/general.webp";
                      }}
                    />
                    <label
                      className={`pos-picture-btn${!online || uploading || !canUpload ? " is-disabled" : ""}`}
                      htmlFor={fieldId("picture")}
                    >
                      {uploading ? <Loader2 size={14} className="pos-spin" aria-hidden="true" /> : <ImagePlus size={14} aria-hidden="true" />}
                      <span>{uploading ? "Uploading…" : draft.imageUrl ? "Change picture" : "Add picture"}</span>
                      <input
                        id={fieldId("picture")}
                        className="sr-only"
                        type="file"
                        accept="image/jpeg,image/png,image/webp"
                        disabled={!online || uploading || !canUpload}
                        onChange={(event) => {
                          const file = event.target.files?.[0];
                          event.target.value = "";
                          void handlePicture(product, file);
                        }}
                      />
                    </label>
                    {draft.imageUrl && (
                      <button
                        type="button"
                        className="pos-picture-remove"
                        disabled={disabled}
                        onClick={() => updateDraft(product.id, { imageUrl: null })}
                      >
                        <Trash2 size={13} aria-hidden="true" />
                        <span>Remove</span>
                      </button>
                    )}
                  </div>

                  <div className="pos-manage-main">
                    <div className="pos-manage-fields pos-manage-fields-wide">
                      <div className="pos-manage-field pos-manage-field-span">
                        <label htmlFor={fieldId("name")}>Product name</label>
                        <input
                          id={fieldId("name")}
                          type="text"
                          maxLength={160}
                          value={draft.name}
                          onChange={(event) => updateDraft(product.id, { name: event.target.value })}
                          disabled={disabled}
                        />
                      </div>
                      <div className="pos-manage-field">
                        <label htmlFor={fieldId("price")}>Price ({currency})</label>
                        <input
                          id={fieldId("price")}
                          type="number"
                          inputMode="decimal"
                          min="0.01"
                          step="0.01"
                          value={draft.price}
                          onChange={(event) => updateDraft(product.id, { price: event.target.value })}
                          disabled={disabled}
                        />
                      </div>
                      <div className="pos-manage-field">
                        <label htmlFor={fieldId("unit")}>Unit</label>
                        <input
                          id={fieldId("unit")}
                          type="text"
                          maxLength={32}
                          placeholder="item, cup, kg"
                          value={draft.unit}
                          onChange={(event) => updateDraft(product.id, { unit: event.target.value })}
                          disabled={disabled}
                        />
                      </div>
                      <div className="pos-manage-field">
                        <label htmlFor={fieldId("category")}>Category</label>
                        <input
                          id={fieldId("category")}
                          type="text"
                          maxLength={60}
                          placeholder="e.g. Drinks"
                          value={draft.category}
                          onChange={(event) => updateDraft(product.id, { category: event.target.value })}
                          disabled={disabled}
                        />
                      </div>
                    </div>

                    <div className="pos-manage-meta">
                      <label className="pos-switch">
                        <input
                          type="checkbox"
                          checked={draft.isAvailable}
                          onChange={(event) => updateDraft(product.id, { isAvailable: event.target.checked })}
                          disabled={disabled}
                        />
                        <span className="pos-switch-track" aria-hidden="true">
                          <span className="pos-switch-thumb" />
                        </span>
                        <span className="pos-switch-label">
                          {draft.isAvailable ? "Available for sale" : "Unavailable for sale"}
                        </span>
                      </label>
                      <span className="pos-manage-price-preview">{formatPosMoney(Number(draft.price) || 0, currency)}</span>
                    </div>

                    <div className="pos-manage-actions">
                      {errors[product.id] && (
                        <p className="pos-manage-error" role="alert">
                          {errors[product.id]}
                        </p>
                      )}
                      {savedId === product.id && (
                        <span className="pos-manage-saved" role="status">
                          <Check size={15} strokeWidth={2.6} aria-hidden="true" />
                          Saved
                        </span>
                      )}
                      <button
                        type="button"
                        className="pos-primary pos-manage-save"
                        onClick={() => handleSave(product)}
                        disabled={!online || !dirty || busy || uploading}
                        aria-label={`Save changes for ${product.name}`}
                      >
                        {busy ? (
                          <>
                            <Loader2 size={15} className="pos-spin" aria-hidden="true" />
                            Saving…
                          </>
                        ) : (
                          "Save"
                        )}
                      </button>
                    </div>
                  </div>
                </article>
              );
            })
          )}
        </div>

        <p className="pos-drawer-foot">
          Pictures are stored securely in your workspace folder. Products marked unavailable are blocked at the till and
          rejected if a queued offline sale arrives for them. Recorded stock is informational and never blocks a sale.
        </p>
      </aside>
    </div>
  );
}
