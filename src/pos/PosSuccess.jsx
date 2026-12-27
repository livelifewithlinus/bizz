import React from "react";
import { Check, Cloud, CloudOff, Loader2, Plus, RefreshCw } from "lucide-react";
import { formatPosDateTime, formatPosMoney } from "../lib/posStore.js";

function syncPresentation(sale, online, syncing) {
  if (sale.status === "synced") {
    return {
      tone: "synced",
      label: "Synced",
      detail: "Saved to your BizTrack workspace.",
      icon: <Cloud size={15} aria-hidden="true" />,
    };
  }
  if (sale.status === "failed") {
    return {
      tone: "failed",
      label: "Sync needs attention",
      detail: sale.lastError || "This sale is safe on this device. Retry the sync to send it again.",
      icon: <CloudOff size={15} aria-hidden="true" />,
    };
  }
  if (sale.status === "local") {
    return {
      tone: "neutral",
      label: "Saved on this device",
      detail: "Offline preview mode — cloud sync is not connected.",
      icon: <Cloud size={15} aria-hidden="true" />,
    };
  }
  if (syncing) {
    return {
      tone: "pending",
      label: "Syncing…",
      detail: "Sending this sale to your workspace.",
      icon: <Loader2 size={15} className="pos-spin" aria-hidden="true" />,
    };
  }
  if (!online) {
    return {
      tone: "pending",
      label: "Waiting for connection",
      detail: "Saved safely on this device. It will sync automatically when you're back online.",
      icon: <Cloud size={15} aria-hidden="true" />,
    };
  }
  return {
    tone: "pending",
    label: "Pending sync",
    detail: "Saved on this device and queued for sync.",
    icon: <Cloud size={15} aria-hidden="true" />,
  };
}

export default function PosSuccess({ sale, online, syncing, onStartNext, onViewSales, onRetry, retrying }) {
  const sync = syncPresentation(sale, online, syncing);
  const paymentLabel = sale.paymentMethod === "mpesa" ? "M-Pesa" : "Cash";

  return (
    <div className="pos-success-overlay">
      <section className="pos-success-card" role="dialog" aria-modal="true" aria-labelledby="pos-success-title">
        <div className="pos-success-mark" aria-hidden="true">
          <span className="pos-success-ring" />
          <span className="pos-success-check">
            <Check size={36} strokeWidth={3} />
          </span>
        </div>

        <div className="pos-success-heading">
          <div className="pos-eyebrow">Sale complete</div>
          <h1 id="pos-success-title">Sale recorded</h1>
          <p>The transaction is saved. You can start the next sale right away.</p>
        </div>

        <div className="pos-receipt">
          <div className="pos-receipt-ref">
            <span>Transaction reference</span>
            <strong>{sale.transactionRef}</strong>
          </div>
          <dl className="pos-receipt-rows">
            <div>
              <dt>Total amount</dt>
              <dd className="pos-receipt-total">{formatPosMoney(sale.total, sale.currency)}</dd>
            </div>
            <div>
              <dt>Payment method</dt>
              <dd>
                {paymentLabel}
                {sale.paymentReference && <small>Ref: {sale.paymentReference}</small>}
              </dd>
            </div>
            <div>
              <dt>Date &amp; time</dt>
              <dd>{formatPosDateTime(sale.occurredAt)}</dd>
            </div>
            <div>
              <dt>Items</dt>
              <dd>
                {sale.itemCount} item{sale.itemCount === 1 ? "" : "s"}
              </dd>
            </div>
            <div>
              <dt>Synchronisation</dt>
              <dd aria-live="polite">
                <span className={`pos-status-pill tone-${sync.tone}`}>
                  {sync.icon}
                  {sync.label}
                </span>
                <small>{sync.detail}</small>
              </dd>
            </div>
          </dl>
        </div>

        {sale.status === "failed" && onRetry && (
          <button
            type="button"
            className="pos-secondary pos-success-retry"
            onClick={onRetry}
            disabled={!online || retrying}
          >
            <RefreshCw size={16} className={retrying ? "pos-spin" : ""} aria-hidden="true" />
            {retrying ? "Retrying…" : online ? "Retry sync" : "Connect to retry"}
          </button>
        )}

        <div className="pos-success-actions">
          <button type="button" className="pos-primary pos-next-sale" onClick={onStartNext} autoFocus>
            <Plus size={19} strokeWidth={2.6} aria-hidden="true" />
            Start next sale
          </button>
          <button type="button" className="pos-text-btn" onClick={onViewSales}>
            View recent sales
          </button>
        </div>
      </section>
    </div>
  );
}
