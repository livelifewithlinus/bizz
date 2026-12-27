import React, { useEffect, useRef } from "react";
import { Cloud, CloudOff, Loader2, RefreshCw, WifiOff, X } from "lucide-react";
import { formatPosMoney, formatPosShortTime } from "../lib/posStore.js";

function statusCopy(sale, syncing) {
  if (sale.status === "synced") {
    return { tone: "synced", label: "Synced", icon: <Cloud size={14} aria-hidden="true" /> };
  }
  if (sale.status === "failed") {
    return { tone: "failed", label: "Needs retry", icon: <CloudOff size={14} aria-hidden="true" /> };
  }
  if (sale.status === "local") {
    return { tone: "neutral", label: "On device", icon: <Cloud size={14} aria-hidden="true" /> };
  }
  if (syncing) {
    return { tone: "pending", label: "Syncing", icon: <Loader2 size={14} className="pos-spin" aria-hidden="true" /> };
  }
  return { tone: "pending", label: "Pending", icon: <Cloud size={14} aria-hidden="true" /> };
}

export default function PosSyncPanel({
  open,
  onClose,
  sales,
  pendingCount,
  failedCount,
  syncing,
  online,
  syncMessage,
  onSyncNow,
  onRetrySale,
  retryingId,
  localMode,
}) {
  const closeRef = useRef(onClose);
  closeRef.current = onClose;

  useEffect(() => {
    if (!open) return undefined;
    const onKeyDown = (event) => {
      if (event.key === "Escape") closeRef.current();
    };
    document.addEventListener("keydown", onKeyDown);
    return () => document.removeEventListener("keydown", onKeyDown);
  }, [open]);

  if (!open) return null;

  const syncedCount = sales.filter((sale) => sale.status === "synced").length;
  const localCount = sales.filter((sale) => sale.status === "local").length;
  const visibleSales = sales.slice(0, 40);

  return (
    <div
      className="pos-drawer-backdrop"
      onMouseDown={(event) => {
        if (event.target === event.currentTarget) onClose();
      }}
    >
      <aside className="pos-drawer pos-sync-drawer" role="dialog" aria-modal="true" aria-labelledby="pos-sync-title">
        <div className="pos-drawer-head">
          <div>
            <div className="pos-eyebrow">Sales &amp; sync</div>
            <h2 id="pos-sync-title">Sales on this device</h2>
          </div>
          <button type="button" className="pos-icon-btn" onClick={onClose} aria-label="Close sales and sync">
            <X size={19} aria-hidden="true" />
          </button>
        </div>

        <div className="pos-sync-summary">
          <div className="pos-sync-counts">
            <span>
              <b>{pendingCount}</b> pending
            </span>
            <span>
              <b>{failedCount}</b> need retry
            </span>
            <span>
              <b>{syncedCount}</b> synced
            </span>
            {localCount > 0 && (
              <span>
                <b>{localCount}</b> on device
              </span>
            )}
          </div>
          {!localMode && (
            <button
              type="button"
              className="pos-ghost-btn"
              onClick={onSyncNow}
              disabled={!online || syncing || pendingCount === 0}
            >
              <RefreshCw size={15} className={syncing ? "pos-spin" : ""} aria-hidden="true" />
              {syncing ? "Syncing…" : "Sync now"}
            </button>
          )}
        </div>

        {!localMode && !online && (
          <div className="pos-banner" role="status">
            <WifiOff size={17} aria-hidden="true" />
            <div>
              <b>You&apos;re offline</b>
              <span>Sales stay safely on this device and sync automatically when the connection returns.</span>
            </div>
          </div>
        )}

        {localMode && (
          <div className="pos-banner pos-banner-neutral" role="status">
            <Cloud size={17} aria-hidden="true" />
            <div>
              <b>Offline preview mode</b>
              <span>Sales are stored on this device only because this preview is not connected to a workspace.</span>
            </div>
          </div>
        )}

        {syncMessage && (
          <p className="pos-sync-message" role="status">
            {syncMessage}
          </p>
        )}

        <div className="pos-sync-list">
          {visibleSales.length === 0 ? (
            <div className="pos-drawer-empty">
              <span aria-hidden="true">
                <Cloud size={26} />
              </span>
              <b>No sales on this device yet</b>
              <p>Completed sales and their sync status will appear here.</p>
            </div>
          ) : (
            visibleSales.map((sale) => {
              const status = statusCopy(sale, syncing);
              return (
                <article className="pos-sale-row" key={sale.id}>
                  <div className="pos-sale-main">
                    <div className="pos-sale-top">
                      <b>{sale.transactionRef}</b>
                      <span className={`pos-status-pill tone-${status.tone}`}>
                        {status.icon}
                        {status.label}
                      </span>
                    </div>
                    <span className="pos-sale-meta">
                      {formatPosShortTime(sale.occurredAt)} · {sale.paymentMethod === "mpesa" ? "M-Pesa" : "Cash"}
                      {sale.paymentReference ? ` · ${sale.paymentReference}` : ""} · {sale.itemCount} item
                      {sale.itemCount === 1 ? "" : "s"}
                    </span>
                    {sale.status === "failed" && (
                      <>
                        <p className="pos-sale-error">{sale.lastError || "Synchronisation needs attention."}</p>
                        <button
                          type="button"
                          className="pos-ghost-btn pos-sale-retry"
                          onClick={() => onRetrySale(sale.id)}
                          disabled={!online || retryingId === sale.id}
                        >
                          <RefreshCw
                            size={14}
                            className={retryingId === sale.id ? "pos-spin" : ""}
                            aria-hidden="true"
                          />
                          {retryingId === sale.id ? "Retrying…" : online ? "Retry sync" : "Connect to retry"}
                        </button>
                      </>
                    )}
                  </div>
                  <strong className="pos-sale-total">{formatPosMoney(sale.total, sale.currency)}</strong>
                </article>
              );
            })
          )}
        </div>

        <p className="pos-drawer-foot">
          Sales are never removed automatically. Pending and failed sales stay on this device and keep their original price and
          items until they are synced.
        </p>
      </aside>
    </div>
  );
}
