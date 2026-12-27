import React, { useEffect, useRef, useState } from "react";
import { Check, Loader2, WifiOff, X } from "lucide-react";
import { formatPosMoney, productImageFor } from "../lib/posStore.js";

export default function PosManagePanel({ open, onClose, products, currency, online, onSave }) {
  const [drafts, setDrafts] = useState({});
  const [errors, setErrors] = useState({});
  const [savingId, setSavingId] = useState("");
  const [savedId, setSavedId] = useState("");
  const savedTimerRef = useRef(null);
  const closeRef = useRef(onClose);
  closeRef.current = onClose;

  useEffect(() => {
    if (!open) return undefined;
    setDrafts(
      Object.fromEntries(
        products.map((product) => [
          product.id,
          { category: product.category || "", isAvailable: product.isAvailable !== false },
        ])
      )
    );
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
      [productId]: { ...(previous[productId] || { category: "", isAvailable: true }), ...patch },
    }));
  }

  async function handleSave(product) {
    const draft = drafts[product.id] || { category: "", isAvailable: product.isAvailable !== false };
    setErrors((previous) => ({ ...previous, [product.id]: "" }));
    setSavingId(product.id);
    setSavedId("");
    try {
      await onSave(product.id, draft.category, draft.isAvailable);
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
            <h2 id="pos-manage-title">Availability &amp; categories</h2>
          </div>
          <button type="button" className="pos-icon-btn" onClick={onClose} aria-label="Close catalogue settings">
            <X size={19} aria-hidden="true" />
          </button>
        </div>

        <p className="pos-drawer-intro">
          Set which products are available for sale at the till and how they are grouped in the POS catalogue. Prices and
          recorded stock are managed in the Inventory screen.
        </p>

        {!online && (
          <div className="pos-banner" role="status">
            <WifiOff size={17} aria-hidden="true" />
            <div>
              <b>You&apos;re offline</b>
              <span>Connect to the internet to change availability or categories. The last saved catalogue is still available to sell.</span>
            </div>
          </div>
        )}

        <div className="pos-manage-list">
          {products.length === 0 ? (
            <div className="pos-drawer-empty">
              <b>No products in this catalogue</b>
              <p>Add products in the Inventory screen before setting availability.</p>
            </div>
          ) : (
            products.map((product) => {
              const draft = drafts[product.id] || {
                category: product.category || "",
                isAvailable: product.isAvailable !== false,
              };
              const dirty =
                draft.category.trim() !== (product.category || "") ||
                draft.isAvailable !== (product.isAvailable !== false);
              const busy = savingId === product.id;
              const fieldId = `pos-manage-category-${product.id}`;
              return (
                <article className="pos-manage-row" key={product.id}>
                  <img
                    className="pos-manage-thumb"
                    src={productImageFor(product)}
                    alt=""
                    width="56"
                    height="56"
                    loading="lazy"
                    onError={(event) => {
                      if (event.currentTarget.dataset.fallback) return;
                      event.currentTarget.dataset.fallback = "true";
                      event.currentTarget.src = "/pos/general.webp";
                    }}
                  />
                  <div className="pos-manage-main">
                    <div className="pos-manage-title">
                      <b>{product.name}</b>
                      <span>
                        {formatPosMoney(product.price, currency)}
                        {product.unit && product.unit !== "item" ? ` / ${product.unit}` : ""}
                      </span>
                    </div>

                    <div className="pos-manage-fields">
                      <div className="pos-manage-field">
                        <label htmlFor={fieldId}>Category</label>
                        <input
                          id={fieldId}
                          type="text"
                          maxLength={60}
                          placeholder="e.g. Drinks"
                          value={draft.category}
                          onChange={(event) => updateDraft(product.id, { category: event.target.value })}
                          disabled={!online || busy}
                        />
                      </div>
                      <label className="pos-switch">
                        <input
                          type="checkbox"
                          checked={draft.isAvailable}
                          onChange={(event) => updateDraft(product.id, { isAvailable: event.target.checked })}
                          disabled={!online || busy}
                        />
                        <span className="pos-switch-track" aria-hidden="true">
                          <span className="pos-switch-thumb" />
                        </span>
                        <span className="pos-switch-label">
                          {draft.isAvailable ? "Available for sale" : "Unavailable for sale"}
                        </span>
                      </label>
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
                        disabled={!online || !dirty || busy}
                        aria-label={`Save catalogue changes for ${product.name}`}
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
          Products marked unavailable are blocked at the till and rejected if a queued offline sale arrives for them. Recorded
          stock is informational and never blocks a sale.
        </p>
      </aside>
    </div>
  );
}
