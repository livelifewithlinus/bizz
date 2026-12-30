import React, { useEffect, useRef } from "react";
import { AlertCircle, ArrowLeft, Banknote, Check, Loader2, Smartphone, X } from "lucide-react";
import { formatPosMoney } from "../lib/posStore.js";

export default function PosCheckout({
  open,
  step,
  lines,
  itemCount,
  total,
  currency,
  paymentMethod,
  allowMpesa = true,
  onSelectMethod,
  paymentReference,
  onReferenceChange,
  error,
  submitting,
  onClose,
  onBack,
  onContinue,
  onConfirm,
}) {
  const dialogRef = useRef(null);
  const closeRef = useRef(onClose);
  const submittingRef = useRef(submitting);
  closeRef.current = onClose;
  submittingRef.current = submitting;

  useEffect(() => {
    if (!open) return undefined;
    const previousFocus = typeof document !== "undefined" ? document.activeElement : null;
    const previousOverflow = document.body.style.overflow;
    document.body.style.overflow = "hidden";
    const onKeyDown = (event) => {
      if (event.key === "Escape" && !submittingRef.current) closeRef.current();
    };
    document.addEventListener("keydown", onKeyDown);
    return () => {
      document.removeEventListener("keydown", onKeyDown);
      document.body.style.overflow = previousOverflow;
      if (previousFocus instanceof HTMLElement) previousFocus.focus();
    };
  }, [open]);

  useEffect(() => {
    if (!open) return undefined;
    const timer = window.setTimeout(() => dialogRef.current?.focus(), 20);
    return () => window.clearTimeout(timer);
  }, [open, step]);

  if (!open) return null;

  const isMpesa = paymentMethod === "mpesa";
  const paymentLabel = isMpesa ? "M-Pesa" : paymentMethod === "cash" ? "Cash" : "Not selected";
  const reference = paymentReference.trim();

  return (
    <div
      className="pos-modal-backdrop"
      onMouseDown={(event) => {
        if (event.target === event.currentTarget && !submitting) onClose();
      }}
    >
      <div
        className="pos-modal pos-checkout-modal"
        role="dialog"
        aria-modal="true"
        aria-labelledby="pos-checkout-title"
        tabIndex={-1}
        ref={dialogRef}
      >
        <div className="pos-modal-head">
          <div>
            <div className="pos-eyebrow">{step === "confirm" ? "Final step" : "Checkout"}</div>
            <h2 id="pos-checkout-title">{step === "confirm" ? "Confirm sale" : "How is the customer paying?"}</h2>
          </div>
          <button
            type="button"
            className="pos-icon-btn"
            onClick={onClose}
            disabled={submitting}
            aria-label="Close checkout"
          >
            <X size={19} aria-hidden="true" />
          </button>
        </div>

        {step === "payment" ? (
          <>
            <div className="pos-order-preview">
              <ul aria-label="Items in this sale">
                {lines.map((line) => (
                  <li key={line.id}>
                    <span>
                      {line.name}
                      <small> × {line.quantity}</small>
                    </span>
                    <b>{formatPosMoney(line.lineTotal, currency)}</b>
                  </li>
                ))}
              </ul>
              <div className="pos-order-preview-total">
                <span>
                  {itemCount} item{itemCount === 1 ? "" : "s"}
                </span>
                <strong>{formatPosMoney(total, currency)}</strong>
              </div>
            </div>

            <fieldset className="pos-pay-group">
              <legend>Payment method</legend>
              <div className="pos-pay-options">
                <label className={`pos-pay-option${paymentMethod === "cash" ? " is-selected" : ""}`}>
                  <input
                    type="radio"
                    name="pos-payment-method"
                    value="cash"
                    checked={paymentMethod === "cash"}
                    onChange={() => onSelectMethod("cash")}
                    disabled={submitting}
                  />
                  <span className="pos-pay-icon" aria-hidden="true">
                    <Banknote size={23} />
                  </span>
                  <span className="pos-pay-copy">
                    <b>Cash</b>
                    <small>Paid at the counter</small>
                  </span>
                  <span className="pos-pay-check" aria-hidden="true">
                    <Check size={15} strokeWidth={3} />
                  </span>
                </label>

                {allowMpesa && (
                  <label className={`pos-pay-option${isMpesa ? " is-selected" : ""}`}>
                    <input
                      type="radio"
                      name="pos-payment-method"
                      value="mpesa"
                      checked={isMpesa}
                      onChange={() => onSelectMethod("mpesa")}
                      disabled={submitting}
                    />
                    <span className="pos-pay-icon" aria-hidden="true">
                      <Smartphone size={23} />
                    </span>
                    <span className="pos-pay-copy">
                      <b>M-Pesa</b>
                      <small>Mobile money transfer</small>
                    </span>
                    <span className="pos-pay-check" aria-hidden="true">
                      <Check size={15} strokeWidth={3} />
                    </span>
                  </label>
                )}
              </div>
            </fieldset>

            {isMpesa && (
              <div className="pos-field pos-mpesa-field">
                <label htmlFor="pos-mpesa-ref">
                  M-Pesa reference <span className="pos-optional">Optional</span>
                </label>
                <input
                  id="pos-mpesa-ref"
                  type="text"
                  inputMode="text"
                  autoComplete="off"
                  autoCapitalize="characters"
                  spellCheck="false"
                  maxLength={64}
                  placeholder="e.g. SFE4K2XYZ9"
                  value={paymentReference}
                  onChange={(event) => onReferenceChange(event.target.value)}
                  aria-describedby="pos-mpesa-help"
                  disabled={submitting}
                />
                <p id="pos-mpesa-help">Enter the confirmation code from the customer&apos;s M-Pesa message if they have one.</p>
              </div>
            )}

            {error && (
              <p className="pos-form-error" role="alert">
                <AlertCircle size={17} aria-hidden="true" />
                <span>{error}</span>
              </p>
            )}

            <div className="pos-modal-actions">
              <button type="button" className="pos-secondary" onClick={onClose} disabled={submitting}>
                Back to order
              </button>
              <button type="button" className="pos-primary" onClick={onContinue} disabled={!paymentMethod || submitting}>
                Continue
              </button>
            </div>
          </>
        ) : (
          <>
            <div className="pos-confirm-hero">
              <span>Total to collect</span>
              <strong>{formatPosMoney(total, currency)}</strong>
              <small>
                {itemCount} item{itemCount === 1 ? "" : "s"}
              </small>
            </div>

            <ul className="pos-confirm-lines" aria-label="Items in this sale">
              {lines.map((line) => (
                <li key={line.id}>
                  <span>
                    {line.name}
                    <small> × {line.quantity}</small>
                  </span>
                  <b>{formatPosMoney(line.lineTotal, currency)}</b>
                </li>
              ))}
            </ul>

            <dl className="pos-confirm-meta">
              <div>
                <dt>Payment method</dt>
                <dd>{paymentLabel}</dd>
              </div>
              {isMpesa && (
                <div>
                  <dt>M-Pesa reference</dt>
                  <dd>{reference || "Not provided"}</dd>
                </div>
              )}
            </dl>

            <p className="pos-confirm-note">
              Recording this sale saves it on this device first, then syncs it to your workspace. Check the amount and payment
              method before confirming.
            </p>

            {error && (
              <p className="pos-form-error" role="alert">
                <AlertCircle size={17} aria-hidden="true" />
                <span>{error}</span>
              </p>
            )}

            <div className="pos-modal-actions">
              <button type="button" className="pos-secondary" onClick={onBack} disabled={submitting}>
                <ArrowLeft size={16} aria-hidden="true" />
                Back
              </button>
              <button type="button" className="pos-primary pos-confirm-btn" onClick={onConfirm} disabled={submitting}>
                {submitting ? (
                  <>
                    <Loader2 size={17} className="pos-spin" aria-hidden="true" />
                    Recording sale…
                  </>
                ) : (
                  <>
                    <Check size={18} strokeWidth={2.6} aria-hidden="true" />
                    Confirm &amp; record sale
                  </>
                )}
              </button>
            </div>
          </>
        )}
      </div>
    </div>
  );
}
