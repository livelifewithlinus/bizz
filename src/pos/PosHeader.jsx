import React from "react";
import { Activity, ArrowLeft, Cloud, CloudOff, RefreshCw, ShoppingCart, Store, UserRound, Wifi, WifiOff } from "lucide-react";

export default function PosHeader({
  businessName,
  appName = "BizTrack",
  brandTagline = "Point of sale",
  salespersonName,
  roleLabel,
  online,
  syncing,
  pendingCount,
  failedCount,
  localMode,
  cartCount,
  onCartClick,
  onSyncClick,
  onExit,
}) {
  let syncLabel = "All synced";
  let syncTone = "synced";
  if (localMode) {
    syncLabel = "Saved on device";
    syncTone = "neutral";
  } else if (syncing) {
    syncLabel = "Syncing…";
    syncTone = "pending";
  } else if (failedCount > 0) {
    syncLabel = `${failedCount} need${failedCount === 1 ? "s" : ""} retry`;
    syncTone = "attention";
  } else if (pendingCount > 0) {
    syncLabel = `${pendingCount} pending`;
    syncTone = "pending";
  }

  return (
    <header className="pos-header">
      <div className="pos-header-inner">
        <div className="pos-brand">
          <span className="pos-brandmark" aria-hidden="true">
            <Activity size={20} strokeWidth={2.4} />
          </span>
          <div className="pos-brand-copy">
            <div className="pos-brand-line">
              <b>{appName}</b>
              <span className="pos-chip">POS</span>
            </div>
            <span className="pos-brand-tag">{brandTagline}</span>
          </div>
        </div>

        <div className="pos-context" aria-label="Current workspace and salesperson">
          <span className="pos-context-item">
            <Store size={15} aria-hidden="true" />
            <span className="pos-context-text">
              <small>Workspace</small>
              <b>{businessName || "Workspace"}</b>
            </span>
          </span>
          <span className="pos-context-divider" aria-hidden="true" />
          <span className="pos-context-item">
            <UserRound size={15} aria-hidden="true" />
            <span className="pos-context-text">
              <small>{roleLabel || "Salesperson"}</small>
              <b>{salespersonName || "Salesperson"}</b>
            </span>
          </span>
        </div>

        <div className="pos-status-group">
          <span
            className={online ? "pos-pill pos-pill-online" : "pos-pill pos-pill-offline"}
            aria-live="polite"
            aria-label={online ? "Online" : "Offline"}
          >
            {online ? <Wifi size={15} aria-hidden="true" /> : <WifiOff size={15} aria-hidden="true" />}
            <span>{online ? "Online" : "Offline"}</span>
          </span>

          <button
            type="button"
            className={`pos-pill pos-sync-pill tone-${syncTone}`}
            onClick={onSyncClick}
            aria-label={`Sync status: ${syncLabel}. Open sales and sync.`}
          >
            {syncing ? (
              <RefreshCw size={15} className="pos-spin" aria-hidden="true" />
            ) : failedCount > 0 ? (
              <CloudOff size={15} aria-hidden="true" />
            ) : (
              <Cloud size={15} aria-hidden="true" />
            )}
            <span>{syncLabel}</span>
          </button>
        </div>

        <div className="pos-action-group">
          <button
            type="button"
            className="pos-cart-btn"
            onClick={onCartClick}
            aria-label={`Open cart, ${cartCount} item${cartCount === 1 ? "" : "s"}`}
          >
            <ShoppingCart size={19} aria-hidden="true" />
            <span className="pos-cart-btn-label">Cart</span>
            {cartCount > 0 && <span className="pos-cart-count" aria-hidden="true">{cartCount > 99 ? "99+" : cartCount}</span>}
          </button>

          <button type="button" className="pos-exit-btn" onClick={onExit} aria-label="Exit point of sale" title="Exit point of sale">
            <ArrowLeft size={17} aria-hidden="true" />
            <span>Exit</span>
          </button>
        </div>
      </div>
    </header>
  );
}
