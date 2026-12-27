import React from "react";
import {
  AlertCircle,
  CloudOff,
  PackageOpen,
  Plus,
  RefreshCw,
  Search,
  SearchX,
  SlidersHorizontal,
  X,
} from "lucide-react";
import { formatPosMoney, formatPosShortTime, productCategoryLabel, productImageFor } from "../lib/posStore.js";

function stockCopy(product) {
  if (product.stock === null || product.stock === undefined) return "Stock not tracked";
  if (product.stock <= 0) return "0 in stock recorded";
  const value = Number.isInteger(product.stock) ? product.stock : Number(product.stock.toFixed(2));
  return `${value} in stock`;
}

function ProductCard({ product, quantity, currency, onAdd }) {
  const image = productImageFor(product);
  const priceValid = product.price > 0;
  const sellable = product.isAvailable && priceValid;
  const category = productCategoryLabel(product);
  const priceLabel = priceValid ? formatPosMoney(product.price, currency) : "Price not set";
  const stock = stockCopy(product);

  let actionLabel;
  if (!product.isAvailable) actionLabel = "Unavailable";
  else if (!priceValid) actionLabel = "Price not set";
  else actionLabel = quantity > 0 ? `${quantity} in order. Tap to add another` : "Add to order";

  return (
    <button
      type="button"
      className={`pos-card${quantity > 0 ? " in-cart" : ""}${!sellable ? " is-disabled" : ""}`}
      onClick={() => onAdd(product)}
      aria-disabled={!sellable}
      aria-label={`${product.name}, ${category}, ${priceLabel}, ${product.isAvailable ? actionLabel : "Unavailable"}`}
    >
      <span className="pos-card-media">
        <img
          src={image}
          alt=""
          loading="lazy"
          decoding="async"
          width="400"
          height="300"
          onError={(event) => {
            if (event.currentTarget.dataset.fallback) return;
            event.currentTarget.dataset.fallback = "true";
            event.currentTarget.src = "/pos/general.webp";
          }}
        />
        {!product.isAvailable && <span className="pos-card-flag">Unavailable</span>}
        {sellable && quantity > 0 && (
          <span className="pos-card-qty" aria-hidden="true">
            {quantity}
          </span>
        )}
      </span>
      <span className="pos-card-body">
        <span className="pos-card-cat">{category}</span>
        <span className="pos-card-name">{product.name}</span>
        <span className="pos-card-bottom">
          <span className="pos-card-price">
            {priceLabel}
            {priceValid && product.unit && product.unit !== "item" && <small> / {product.unit}</small>}
          </span>
          {sellable ? (
            <span className="pos-card-add" aria-hidden="true">
              <Plus size={18} strokeWidth={2.6} />
            </span>
          ) : (
            <span className="pos-card-blocked" aria-hidden="true">
              {product.isAvailable ? "No price" : "Blocked"}
            </span>
          )}
        </span>
        <span className={`pos-card-stock${product.stock !== null && product.stock <= 0 ? " is-zero" : ""}`}>{stock}</span>
      </span>
    </button>
  );
}

function CardSkeleton() {
  return (
    <div className="pos-skeleton-card" aria-hidden="true">
      <div className="pos-skeleton-media pos-shimmer" />
      <div className="pos-skeleton-body">
        <div className="pos-skeleton-line short pos-shimmer" />
        <div className="pos-skeleton-line pos-shimmer" />
        <div className="pos-skeleton-line medium pos-shimmer" />
      </div>
    </div>
  );
}

export default function PosCatalogue({
  products,
  visibleProducts,
  loading,
  refreshing,
  error,
  source,
  cachedAt,
  online,
  query,
  onQueryChange,
  category,
  categories,
  onCategoryChange,
  cartQuantities,
  currency,
  onAddProduct,
  onRefresh,
  canManageCatalogue,
  onOpenManage,
  onClearFilters,
}) {
  const hasProducts = products.length > 0;
  const showSkeleton = loading && !hasProducts;
  const showError = !loading && !hasProducts && Boolean(error);
  const showEmpty = !loading && !hasProducts && !error;
  const showNoMatches = !loading && hasProducts && visibleProducts.length === 0;
  const hasFilters = query.trim().length > 0 || category !== "All";

  let banner = null;
  if (source === "demo") {
    banner = (
      <div className="pos-banner pos-banner-neutral" role="status">
        <CloudOff size={17} aria-hidden="true" />
        <div>
          <b>Local preview catalogue</b>
          <span>Sample products for this offline preview. Sales in this mode are saved on this device only.</span>
        </div>
      </div>
    );
  } else if (source === "cache" && (hasProducts || loading)) {
    const savedLabel = cachedAt ? `Saved ${formatPosShortTime(cachedAt)}` : "No saved timestamp";
    banner = (
      <div className="pos-banner" role="status">
        <CloudOff size={17} aria-hidden="true" />
        <div>
          <b>{online ? "Showing the saved catalogue" : "You're offline — showing the saved catalogue"}</b>
          <span>
            {error && online ? "The workspace could not be reached just now. " : "Products and prices were cached on this device. "}
            {savedLabel}.
          </span>
        </div>
      </div>
    );
  }

  return (
    <section className="pos-catalogue" aria-labelledby="pos-catalogue-title">
      <div className="pos-catalogue-head">
        <div>
          <div className="pos-eyebrow">New sale</div>
          <h1 id="pos-catalogue-title">What are we selling?</h1>
          <p>Tap a product to add it to the order. Tap again to increase the quantity.</p>
        </div>
        <div className="pos-catalogue-actions">
          {canManageCatalogue && (
            <button type="button" className="pos-ghost-btn" onClick={onOpenManage}>
              <SlidersHorizontal size={16} aria-hidden="true" />
              <span>Catalogue</span>
            </button>
          )}
          <button
            type="button"
            className="pos-icon-btn"
            onClick={onRefresh}
            disabled={refreshing || loading}
            aria-label={refreshing ? "Refreshing product catalogue" : "Refresh product catalogue"}
            title="Refresh catalogue"
          >
            <RefreshCw size={18} className={refreshing ? "pos-spin" : ""} aria-hidden="true" />
          </button>
        </div>
      </div>

      {banner}

      <div className="pos-tools">
        <div className="pos-search">
          <Search size={19} aria-hidden="true" />
          <input
            id="pos-search"
            type="search"
            inputMode="search"
            autoComplete="off"
            placeholder="Search products or categories"
            aria-label="Search products"
            value={query}
            onChange={(event) => onQueryChange(event.target.value)}
          />
          {query && (
            <button type="button" className="pos-search-clear" onClick={() => onQueryChange("")} aria-label="Clear search">
              <X size={17} aria-hidden="true" />
            </button>
          )}
        </div>

        {categories.length > 1 && (
          <div className="pos-chips" role="group" aria-label="Filter by category">
            {categories.map((name) => (
              <button
                key={name}
                type="button"
                className={`pos-chip-btn${category === name ? " is-active" : ""}`}
                aria-pressed={category === name}
                onClick={() => onCategoryChange(name)}
              >
                {name}
              </button>
            ))}
          </div>
        )}
      </div>

      {hasProducts && !showSkeleton && (
        <div className="pos-result-meta" aria-live="polite">
          <span>
            {visibleProducts.length} product{visibleProducts.length === 1 ? "" : "s"}
            {category !== "All" ? ` in ${category}` : ""}
          </span>
          {hasFilters && (
            <button type="button" className="pos-text-btn pos-clear-filters" onClick={onClearFilters}>
              Clear filters
            </button>
          )}
        </div>
      )}

      {showSkeleton && (
        <div className="pos-grid" role="status" aria-label="Loading products">
          <span className="sr-only">Loading products…</span>
          {Array.from({ length: 8 }).map((_, index) => (
            <CardSkeleton key={index} />
          ))}
        </div>
      )}

      {showError && (
        <div className="pos-state" role="alert">
          <span className="pos-state-icon pos-state-error" aria-hidden="true">
            <AlertCircle size={26} />
          </span>
          <h2>The catalogue couldn&apos;t be loaded</h2>
          <p>{error || "Check your connection and try again. Saved products will appear here when available."}</p>
          <button type="button" className="pos-primary" onClick={onRefresh} disabled={refreshing}>
            <RefreshCw size={17} className={refreshing ? "pos-spin" : ""} aria-hidden="true" />
            {refreshing ? "Trying again…" : "Try again"}
          </button>
        </div>
      )}

      {showEmpty && (
        <div className="pos-state">
          <span className="pos-state-icon" aria-hidden="true">
            <PackageOpen size={28} />
          </span>
          <h2>No products to sell yet</h2>
          <p>Products added by your business Owner will appear here automatically. Pull the latest catalogue to check again.</p>
          <button type="button" className="pos-ghost-btn" onClick={onRefresh} disabled={refreshing}>
            <RefreshCw size={16} className={refreshing ? "pos-spin" : ""} aria-hidden="true" />
            Refresh catalogue
          </button>
        </div>
      )}

      {showNoMatches && (
        <div className="pos-state">
          <span className="pos-state-icon" aria-hidden="true">
            <SearchX size={28} />
          </span>
          <h2>No products match</h2>
          <p>Try a different search or choose another category.</p>
          <button type="button" className="pos-ghost-btn" onClick={onClearFilters}>
            Clear search &amp; filters
          </button>
        </div>
      )}

      {visibleProducts.length > 0 && !showSkeleton && (
        <div className="pos-grid">
          {visibleProducts.map((product, index) => (
            <div className="pos-card-wrap" key={product.id} style={{ "--pos-card-index": Math.min(index, 11) }}>
              <ProductCard
                product={product}
                quantity={cartQuantities[product.id] || 0}
                currency={currency}
                onAdd={onAddProduct}
              />
            </div>
          ))}
        </div>
      )}
    </section>
  );
}
