import React from "react";
import { ArrowRight, Minus, Plus, ShoppingBag, ShoppingCart, Trash2, X } from "lucide-react";
import { MAX_LINE_QUANTITY, formatPosMoney, productImageFor } from "../lib/posStore.js";

export default function PosCart({
  open,
  onOpen,
  onClose,
  lines,
  itemCount,
  total,
  currency,
  onChangeQty,
  onRemove,
  onClear,
  onCheckout,
}) {
  const empty = lines.length === 0;

  return (
    <>
      <button
        type="button"
        className={`pos-sheet-backdrop${open ? " is-open" : ""}`}
        aria-label="Close order"
        tabIndex={open ? 0 : -1}
        onClick={onClose}
      />

      <aside className={`pos-cart-panel${open ? " is-open" : ""}`} aria-label="Current order">
        <div className="pos-cart-head">
          <div>
            <div className="pos-eyebrow">Order</div>
            <h2 id="pos-cart-heading" tabIndex={-1}>
              Current order
            </h2>
          </div>
          <div className="pos-cart-head-actions">
            {!empty && (
              <button type="button" className="pos-text-btn" onClick={onClear}>
                Clear
              </button>
            )}
            <button type="button" className="pos-icon-btn pos-sheet-close" onClick={onClose} aria-label="Close order">
              <X size={19} aria-hidden="true" />
            </button>
          </div>
        </div>

        {empty ? (
          <div className="pos-cart-empty">
            <span className="pos-cart-empty-icon" aria-hidden="true">
              <ShoppingBag size={26} />
            </span>
            <b>Your order is empty</b>
            <p>Tap a product to add it to the order.</p>
          </div>
        ) : (
          <ul className="pos-cart-lines" aria-label="Items in this order">
            {lines.map((line) => (
              <li className="pos-cart-line" key={line.id}>
                <img
                  className="pos-cart-thumb"
                  src={productImageFor(line)}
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
                <div className="pos-cart-line-copy">
                  <b>{line.name}</b>
                  <span className="pos-cart-unit">
                    {formatPosMoney(line.price, currency)}
                    {line.unit && line.unit !== "item" ? ` / ${line.unit}` : ""}
                  </span>
                  <div className="pos-stepper" role="group" aria-label={`Quantity for ${line.name}`}>
                    <button
                      type="button"
                      onClick={() => onChangeQty(line.id, line.quantity - 1)}
                      aria-label={line.quantity <= 1 ? `Remove ${line.name} from order` : `Decrease quantity of ${line.name}`}
                    >
                      <Minus size={15} strokeWidth={2.6} aria-hidden="true" />
                    </button>
                    <span aria-live="polite" aria-label={`Quantity: ${line.quantity}`}>
                      {line.quantity}
                    </span>
                    <button
                      type="button"
                      onClick={() => onChangeQty(line.id, line.quantity + 1)}
                      disabled={line.quantity >= MAX_LINE_QUANTITY}
                      aria-label={`Increase quantity of ${line.name}`}
                    >
                      <Plus size={15} strokeWidth={2.6} aria-hidden="true" />
                    </button>
                  </div>
                </div>
                <div className="pos-cart-line-end">
                  <b>{formatPosMoney(line.lineTotal, currency)}</b>
                  <button
                    type="button"
                    className="pos-remove-btn"
                    onClick={() => onRemove(line.id)}
                    aria-label={`Remove ${line.name} from order`}
                  >
                    <Trash2 size={15} aria-hidden="true" />
                  </button>
                </div>
              </li>
            ))}
          </ul>
        )}

        <div className="pos-cart-summary">
          <div className="pos-cart-row">
            <span>Items</span>
            <b>{itemCount}</b>
          </div>
          <div className="pos-cart-total">
            <span>Total</span>
            <strong>{formatPosMoney(total, currency)}</strong>
          </div>
          <button
            type="button"
            className="pos-primary pos-checkout-btn"
            onClick={onCheckout}
            disabled={empty}
            aria-disabled={empty}
          >
            <span>Checkout</span>
            {!empty && <span className="pos-checkout-amount">{formatPosMoney(total, currency)}</span>}
            <ArrowRight size={18} aria-hidden="true" />
          </button>
          <p className="pos-cart-hint">Choose Cash or M-Pesa on the next step.</p>
        </div>
      </aside>

      {!open && itemCount > 0 && (
        <button
          type="button"
          className="pos-mobile-cart"
          onClick={onOpen}
          aria-label={`View order, ${itemCount} item${itemCount === 1 ? "" : "s"}, ${formatPosMoney(total, currency)}`}
        >
          <span className="pos-mobile-cart-info">
            <small>{itemCount} item{itemCount === 1 ? "" : "s"}</small>
            <strong>{formatPosMoney(total, currency)}</strong>
          </span>
          <span className="pos-mobile-cart-action">
            <ShoppingCart size={18} aria-hidden="true" />
            View order
          </span>
        </button>
      )}
    </>
  );
}
