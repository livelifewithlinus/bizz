import React, { useCallback, useEffect, useMemo, useRef, useState } from "react";
import { AlertCircle, ArrowLeft, CheckCircle2, ShieldAlert } from "lucide-react";
import PosHeader from "./pos/PosHeader.jsx";
import PosCatalogue from "./pos/PosCatalogue.jsx";
import PosCart from "./pos/PosCart.jsx";
import PosCheckout from "./pos/PosCheckout.jsx";
import PosSuccess from "./pos/PosSuccess.jsx";
import PosSyncPanel from "./pos/PosSyncPanel.jsx";
import PosManagePanel from "./pos/PosManagePanel.jsx";
import { supabase, supabaseConfigured, biztrackDb, uploadProductImage, removeProductImageByUrl } from "./lib/supabase.js";
import { hasPermission, roleLabel } from "./lib/access.js";
import {
  MAX_LINE_QUANTITY,
  MPESA_REFERENCE_PATTERN,
  POS_DEMO_PRODUCTS,
  formatPosMoney,
  friendlySyncError,
  listLocalSales,
  makeSaleSnapshot,
  normalizePosProduct,
  normalizeProductImageUrl,
  productCategoryLabel,
  queueLocalSale,
  readCachedProducts,
  replaceCachedProducts,
  retryLocalSale,
  roundMoney,
  syncPendingSales,
} from "./lib/posStore.js";
import "./pos.css";

export default function PointOfSale(props) {
  const { access, isOwner, onExit, features } = props;
  if (features?.pos === false) {
    return (
      <div className="pos-root pos-gate-root">
        <div className="pos-gate-card">
          <span className="pos-gate-icon" aria-hidden="true">
            <ShieldAlert size={28} />
          </span>
          <div className="pos-eyebrow">BizTrack POS</div>
          <h1>Point of Sale is switched off</h1>
          <p>
            The platform Developer has turned off Point of Sale in System Studio. Turn it back on there to restore the
            till for every workspace.
          </p>
          <button type="button" className="pos-primary" onClick={onExit}>
            <ArrowLeft size={17} aria-hidden="true" />
            Back to workspace
          </button>
        </div>
      </div>
    );
  }
  const allowed =
    isOwner ||
    (hasPermission(access, "sales.create") &&
      hasPermission(access, "products.read", "inventory.read", "inventory.manage"));
  if (!allowed) {
    return (
      <div className="pos-root pos-gate-root">
        <div className="pos-gate-card">
          <span className="pos-gate-icon" aria-hidden="true">
            <ShieldAlert size={28} />
          </span>
          <div className="pos-eyebrow">BizTrack POS</div>
          <h1>Point of Sale isn&apos;t available for your role</h1>
          <p>
            Your role can open this workspace, but it doesn&apos;t include recording sales and viewing products. Ask the Owner
            if you need till access.
          </p>
          <button type="button" className="pos-primary" onClick={onExit}>
            <ArrowLeft size={17} aria-hidden="true" />
            Back to workspace
          </button>
        </div>
      </div>
    );
  }
  return <PosTerminal {...props} />;
}

function PosTerminal({ businessId, businessName, currency = "KES", user, access, isOwner, online, onExit, salespersonName, branding, features }) {
  const localMode = !supabaseConfigured;
  const appName = branding?.app_name || "BizTrack";
  const brandTagline = branding?.tagline || "Point of sale";
  const footerNote = branding?.pos_footer || "Sales are saved on this device first, then synced to your workspace.";
  const allowMpesa = features?.mpesa !== false;
  const paymentMethods = allowMpesa ? ["cash", "mpesa"] : ["cash"];
  const workspaceId = businessId || "local-preview";
  const userId = user?.id || "local";
  const displayCurrency = currency || "KES";
  const cashierName = salespersonName || user?.user_metadata?.full_name || user?.email || "Salesperson";
  const isOnline = Boolean(online) && (typeof navigator === "undefined" || navigator.onLine !== false);
  const canManageCatalogue =
    !localMode && Boolean(businessId) && (isOwner || hasPermission(access, "products.edit", "inventory.manage"));

  const [products, setProducts] = useState([]);
  const [productsLoading, setProductsLoading] = useState(true);
  const [productsError, setProductsError] = useState("");
  const [refreshing, setRefreshing] = useState(false);
  const [source, setSource] = useState(localMode ? "demo" : "live");
  const [cachedAt, setCachedAt] = useState(null);
  const [query, setQuery] = useState("");
  const [category, setCategory] = useState("All");

  const [localSales, setLocalSales] = useState([]);
  const [syncing, setSyncing] = useState(false);
  const [syncMessage, setSyncMessage] = useState("");
  const [syncOpen, setSyncOpen] = useState(false);
  const [retryingId, setRetryingId] = useState("");

  const [cart, setCart] = useState({});
  const cartRef = useRef({});
  const [cartOpen, setCartOpen] = useState(false);

  const [checkoutOpen, setCheckoutOpen] = useState(false);
  const [checkoutStep, setCheckoutStep] = useState("payment");
  const [paymentMethod, setPaymentMethod] = useState("");
  const [paymentReference, setPaymentReference] = useState("");
  const [checkoutError, setCheckoutError] = useState("");
  const [submitting, setSubmitting] = useState(false);
  const submittingRef = useRef(false);
  const [completedSaleId, setCompletedSaleId] = useState(null);
  const [manageOpen, setManageOpen] = useState(false);

  const [toast, setToast] = useState(null);
  const toastTimerRef = useRef(null);
  const [announcement, setAnnouncement] = useState("");
  const loadTokenRef = useRef(0);
  const syncingRef = useRef(false);
  const syncAgainRef = useRef(false);
  const syncKeyRef = useRef("");
  const wasOnlineRef = useRef(isOnline);

  const notify = useCallback((message, tone = "info") => {
    setToast({ id: Date.now(), message, tone });
    if (toastTimerRef.current) window.clearTimeout(toastTimerRef.current);
    toastTimerRef.current = window.setTimeout(() => setToast(null), 3600);
  }, []);

  useEffect(
    () => () => {
      if (toastTimerRef.current) window.clearTimeout(toastTimerRef.current);
    },
    []
  );

  const applyCart = useCallback((updater) => {
    const next = typeof updater === "function" ? updater(cartRef.current) : updater;
    cartRef.current = next;
    setCart(next);
  }, []);

  const refreshLocalSales = useCallback(async () => {
    try {
      const rows = await listLocalSales(workspaceId, userId);
      setLocalSales(rows);
    } catch (error) {
      console.warn("[v0] POS local sales could not be read:", error);
    }
  }, [workspaceId, userId]);

  const loadCatalogue = useCallback(
    async ({ background = false } = {}) => {
      if (localMode) {
        setProducts(POS_DEMO_PRODUCTS.map(normalizePosProduct));
        setSource("demo");
        setCachedAt(null);
        setProductsError("");
        setProductsLoading(false);
        setRefreshing(false);
        return;
      }
      if (!businessId) {
        setProductsLoading(false);
        return;
      }
      const token = ++loadTokenRef.current;
      if (background) setRefreshing(true);
      else setProductsLoading(true);

      let liveError = null;
      if (isOnline) {
        try {
          let rows;
          const primary = await biztrackDb().rpc("pos_list_products", { p_business: businessId });
          if (primary.error) {
            const missing =
              primary.error.code === "PGRST202" ||
              /Could not find the function|schema cache/i.test(primary.error.message || "");
            if (!missing) throw primary.error;
            const legacy = await biztrackDb().rpc("list_sales_products", { p_business: businessId });
            if (legacy.error) throw legacy.error;
            rows = legacy.data || [];
          } else {
            rows = primary.data || [];
          }
          if (token !== loadTokenRef.current) return;
          const normalized = (rows || []).map(normalizePosProduct).filter((product) => product.isActive);
          setProducts(normalized);
          setSource("live");
          setCachedAt(new Date().toISOString());
          setProductsError("");
          setProductsLoading(false);
          setRefreshing(false);
          replaceCachedProducts(businessId, normalized).catch((error) =>
            console.warn("[v0] POS catalogue cache write failed:", error)
          );
          return;
        } catch (error) {
          liveError = error;
        }
      }

      if (token !== loadTokenRef.current) return;
      try {
        const cached = await readCachedProducts(businessId);
        if (token !== loadTokenRef.current) return;
        if (cached.products.length) {
          setProducts(cached.products.map(normalizePosProduct));
          setSource("cache");
          setCachedAt(cached.cachedAt);
          setProductsError(liveError ? liveError.message || "The catalogue could not be refreshed." : "");
        } else {
          setProducts([]);
          setSource("cache");
          setCachedAt(null);
          setProductsError(liveError ? liveError.message || "The catalogue could not be loaded." : "");
        }
      } catch (cacheError) {
        setProducts([]);
        setSource("cache");
        setCachedAt(null);
        setProductsError(liveError?.message || cacheError.message || "The catalogue could not be loaded.");
      } finally {
        setProductsLoading(false);
        setRefreshing(false);
      }
    },
    [businessId, isOnline, localMode]
  );

  const runSync = useCallback(
    async ({ manual = false } = {}) => {
      if (localMode || !businessId || !user?.id) return { skipped: "unavailable" };
      if (syncingRef.current) {
        syncAgainRef.current = true;
        if (manual) notify("Sync is already running — it will finish in a moment.");
        return { skipped: "busy" };
      }
      if (!isOnline) {
        if (manual) setSyncMessage("You're offline. Pending sales are safe on this device and will sync automatically.");
        return { skipped: "offline" };
      }
      syncingRef.current = true;
      setSyncing(true);
      if (manual) setSyncMessage("");
      try {
        const outcome = await syncPendingSales({
          db: biztrackDb(),
          auth: supabase.auth,
          businessId,
          userId: user.id,
          isOnline,
        });
        const rows = await listLocalSales(workspaceId, user.id);
        setLocalSales(rows);
        const pending = rows.filter((sale) => sale.status === "pending").length;
        const failed = rows.filter((sale) => sale.status === "failed").length;
        if (manual) {
          setSyncMessage(
            failed
              ? `${failed} sale${failed === 1 ? "" : "s"} need attention. Open the sale below to see why, then retry.`
              : pending
                ? `${pending} sale${pending === 1 ? " is" : "s are"} still waiting to sync.`
                : "Everything on this device is synced."
          );
        }
        return outcome;
      } catch (error) {
        const message = friendlySyncError(error);
        setSyncMessage(message);
        if (manual) notify(message, "error");
        return { error };
      } finally {
        syncingRef.current = false;
        setSyncing(false);
        if (syncAgainRef.current) {
          syncAgainRef.current = false;
          window.setTimeout(() => {
            void runSync();
          }, 0);
        }
      }
    },
    [businessId, isOnline, localMode, notify, user?.id, workspaceId]
  );

  useEffect(() => {
    void loadCatalogue();
  }, [loadCatalogue]);

  useEffect(() => {
    void refreshLocalSales();
  }, [refreshLocalSales]);

  const pendingCount = localSales.filter((sale) => sale.status === "pending").length;
  const failedCount = localSales.filter((sale) => sale.status === "failed").length;

  useEffect(() => {
    syncKeyRef.current = "";
  }, [businessId, user?.id]);

  useEffect(() => {
    if (localMode || !businessId || !user?.id || !isOnline || pendingCount === 0) return;
    const key = `${businessId}:${user.id}`;
    if (syncKeyRef.current === key) return;
    syncKeyRef.current = key;
    void runSync();
  }, [businessId, isOnline, localMode, pendingCount, runSync, user?.id]);

  useEffect(() => {
    const wasOnline = wasOnlineRef.current;
    wasOnlineRef.current = isOnline;
    if (wasOnline || !isOnline || localMode || !businessId || !user?.id) return;
    void loadCatalogue({ background: true });
    void runSync();
  }, [businessId, isOnline, loadCatalogue, localMode, runSync, user?.id]);

  useEffect(() => {
    if (localMode || !isOnline || !businessId || !user?.id || pendingCount === 0) return undefined;
    const timer = window.setInterval(() => {
      if (document.visibilityState !== "hidden" && !syncingRef.current) void runSync();
    }, 40000);
    return () => window.clearInterval(timer);
  }, [businessId, isOnline, localMode, pendingCount, runSync, user?.id]);

  useEffect(() => {
    if (localMode || !businessId || !user?.id) return undefined;
    const onVisible = () => {
      if (document.visibilityState === "visible" && isOnline) {
        void loadCatalogue({ background: true });
        if (pendingCount > 0) void runSync();
      }
    };
    document.addEventListener("visibilitychange", onVisible);
    return () => document.removeEventListener("visibilitychange", onVisible);
  }, [businessId, isOnline, loadCatalogue, localMode, pendingCount, runSync, user?.id]);

  useEffect(() => {
    const onKeyDown = (event) => {
      if (event.key !== "Escape") return;
      if (manageOpen) setManageOpen(false);
      else if (syncOpen) setSyncOpen(false);
      else if (cartOpen) setCartOpen(false);
    };
    window.addEventListener("keydown", onKeyDown);
    return () => window.removeEventListener("keydown", onKeyDown);
  }, [cartOpen, manageOpen, syncOpen]);

  const productMap = useMemo(() => new Map(products.map((product) => [product.id, product])), [products]);

  useEffect(() => {
    const current = cartRef.current;
    const keys = Object.keys(current);
    if (!keys.length) return;
    const next = {};
    let changed = false;
    for (const id of keys) {
      const product = productMap.get(id);
      if (product && product.isAvailable && product.price > 0) next[id] = current[id];
      else changed = true;
    }
    if (changed) applyCart(next);
  }, [productMap, applyCart]);

  const cartLines = useMemo(
    () =>
      Object.entries(cart)
        .map(([id, quantity]) => {
          const product = productMap.get(id);
          if (!product) return null;
          return { ...product, quantity, lineTotal: roundMoney(product.price * quantity) };
        })
        .filter(Boolean),
    [cart, productMap]
  );
  const cartCount = cartLines.reduce((sum, line) => sum + line.quantity, 0);
  const cartTotal = roundMoney(cartLines.reduce((sum, line) => sum + line.lineTotal, 0));

  const categories = useMemo(() => {
    const names = new Set(products.map(productCategoryLabel));
    return ["All", ...Array.from(names).sort((a, b) => a.localeCompare(b))];
  }, [products]);

  useEffect(() => {
    if (category !== "All" && !categories.includes(category)) setCategory("All");
  }, [categories, category]);

  const visibleProducts = useMemo(() => {
    const needle = query.trim().toLowerCase();
    return products
      .filter((product) => {
        const matchesCategory = category === "All" || productCategoryLabel(product) === category;
        const matchesQuery =
          !needle || [product.name, product.category, product.sku].filter(Boolean).join(" ").toLowerCase().includes(needle);
        return matchesCategory && matchesQuery;
      })
      .sort((a, b) => Number(b.isAvailable) - Number(a.isAvailable) || a.name.localeCompare(b.name));
  }, [products, query, category]);

  const completedSale = completedSaleId ? localSales.find((sale) => sale.id === completedSaleId) || null : null;

  const addProduct = useCallback(
    (product) => {
      if (!product || !product.isAvailable || !(product.price > 0)) return;
      const current = cartRef.current[product.id] || 0;
      if (current >= MAX_LINE_QUANTITY) {
        notify(`The maximum quantity of ${MAX_LINE_QUANTITY} has been reached for ${product.name}.`);
        return;
      }
      applyCart({ ...cartRef.current, [product.id]: current + 1 });
      setAnnouncement(`${product.name} added to the order. Quantity ${current + 1}.`);
    },
    [applyCart, notify]
  );

  const changeQty = useCallback(
    (id, quantity) => {
      const current = cartRef.current[id] || 0;
      const next = { ...cartRef.current };
      if (quantity <= 0) delete next[id];
      else next[id] = Math.min(Math.floor(quantity), MAX_LINE_QUANTITY);
      const nextQuantity = next[id] || 0;
      if (nextQuantity === current) return;
      applyCart(next);
      setAnnouncement(quantity <= 0 ? "Item removed from the order." : `Quantity updated to ${nextQuantity}.`);
    },
    [applyCart]
  );

  const removeLine = useCallback(
    (id) => {
      const product = productMap.get(id);
      const next = { ...cartRef.current };
      delete next[id];
      applyCart(next);
      setAnnouncement(`${product?.name || "Item"} removed from the order.`);
    },
    [applyCart, productMap]
  );

  const clearCart = useCallback(() => {
    applyCart({});
    setAnnouncement("Order cleared.");
  }, [applyCart]);

  function openCheckout() {
    if (!cartRef.current || Object.keys(cartRef.current).length === 0) return;
    setPaymentMethod("");
    setPaymentReference("");
    setCheckoutError("");
    setCheckoutStep("payment");
    setCheckoutOpen(true);
    setCartOpen(false);
  }

  function handleSelectMethod(method) {
    if (!paymentMethods.includes(method)) return;
    setPaymentMethod(method);
    setCheckoutError("");
    if (method === "cash") setPaymentReference("");
  }

  function continueCheckout() {
    if (!cartLines.length) {
      setCheckoutError("Add at least one product before checking out.");
      return;
    }
    if (!paymentMethods.includes(paymentMethod)) {
      setCheckoutError(allowMpesa ? "Choose Cash or M-Pesa to continue." : "Choose Cash to continue.");
      return;
    }
    const reference = paymentReference.trim();
    if (paymentMethod === "mpesa" && reference && !MPESA_REFERENCE_PATTERN.test(reference)) {
      setCheckoutError("Enter a valid M-Pesa reference or leave it blank.");
      return;
    }
    setCheckoutError("");
    setCheckoutStep("confirm");
  }

  async function recordSale() {
    if (submittingRef.current) return;
    if (!cartLines.length) {
      setCheckoutError("Your order is empty. Add a product before confirming.");
      return;
    }
    if (!paymentMethods.includes(paymentMethod)) {
      setCheckoutError(allowMpesa ? "Choose Cash or M-Pesa before confirming." : "Choose Cash before confirming.");
      setCheckoutStep("payment");
      return;
    }
    submittingRef.current = true;
    setSubmitting(true);
    setCheckoutError("");
    try {
      const sale = makeSaleSnapshot({
        businessId: workspaceId,
        userId,
        salespersonName: cashierName,
        currency: displayCurrency,
        lines: cartLines.map((line) => ({
          productId: line.id,
          name: line.name,
          category: line.category,
          quantity: line.quantity,
          unitPrice: line.price,
        })),
        paymentMethod,
        paymentReference: paymentMethod === "mpesa" ? paymentReference : "",
        initialStatus: supabaseConfigured ? "pending" : "local",
      });
      await queueLocalSale(sale);
      setLocalSales((previous) => [sale, ...previous]);
      setCompletedSaleId(sale.id);
      applyCart({});
      setPaymentMethod("");
      setPaymentReference("");
      setCheckoutStep("payment");
      setCheckoutOpen(false);
      setAnnouncement(
        `Sale recorded. ${formatPosMoney(sale.total, displayCurrency)} paid by ${sale.paymentMethod === "mpesa" ? "M-Pesa" : "Cash"}.`
      );
      if (supabaseConfigured && businessId && user?.id && isOnline) void runSync();
    } catch (error) {
      setCheckoutError(error?.message || "The sale could not be saved on this device. Your order is still here — please try again.");
    } finally {
      submittingRef.current = false;
      setSubmitting(false);
    }
  }

  function startNextSale() {
    setCompletedSaleId(null);
    setCheckoutError("");
    setAnnouncement("Ready for the next sale.");
  }

  async function handleRetrySale(saleId) {
    if (retryingId) return;
    setRetryingId(saleId);
    try {
      await retryLocalSale(saleId, userId);
      await refreshLocalSales();
      if (isOnline) await runSync({ manual: true });
      else notify("This sale is ready to retry. Connect to the internet to send it.");
    } catch (error) {
      notify(error?.message || "This sale could not be retried.", "error");
    } finally {
      setRetryingId("");
    }
  }

  async function handleManualSync() {
    if (localMode) {
      setSyncMessage("Offline preview mode — sales are stored on this device only.");
      return;
    }
    await runSync({ manual: true });
  }

  async function saveProductDetails(productId, draft) {
    if (!canManageCatalogue) throw new Error("Your role cannot change catalogue settings.");
    if (!isOnline) throw new Error("Connect to the internet to change products.");
    const previous = products.find((product) => product.id === productId);
    const cleanName = String(draft.name || "").trim();
    const cleanPrice = Number(draft.price);
    if (!cleanName) throw new Error("Enter a product name.");
    if (!Number.isFinite(cleanPrice) || cleanPrice <= 0) throw new Error("Enter a selling price above zero.");
    const cleanImage = normalizeProductImageUrl(draft.imageUrl);
    const { data, error } = await biztrackDb().rpc("pos_save_product", {
      p_business: businessId,
      p_product: productId,
      p_name: cleanName,
      p_sku: String(draft.sku || "").trim() || null,
      p_unit: String(draft.unit || "").trim() || "item",
      p_category: String(draft.category || "").trim() || null,
      p_selling_price: cleanPrice,
      p_image_url: cleanImage,
      p_available: Boolean(draft.isAvailable),
    });
    if (error) throw error;
    const nextProduct = normalizePosProduct({
      ...previous,
      id: productId,
      name: data.name,
      sku: data.sku,
      unit: data.unit,
      category: data.category,
      selling_price: data.selling_price,
      image_url: data.image_url,
      is_available: data.is_available,
      updated_at: data.updated_at,
    });
    const updatedProducts = products.map((product) => (product.id === productId ? nextProduct : product));
    setProducts(updatedProducts);
    replaceCachedProducts(businessId, updatedProducts).catch((cacheError) =>
      console.warn("[v0] POS catalogue cache update failed:", cacheError)
    );
    // Replace, don't accumulate: drop the previous upload once the new picture is saved.
    if (previous?.imageUrl && previous.imageUrl !== nextProduct.imageUrl) {
      removeProductImageByUrl(previous.imageUrl).catch(() => {});
    }
    return nextProduct;
  }

  async function handleUploadProductImage(productId, file) {
    if (!canManageCatalogue) throw new Error("Your role cannot change product pictures.");
    if (!isOnline) throw new Error("Connect to the internet to upload pictures.");
    return uploadProductImage(businessId, productId, file);
  }

  function handleRefreshCatalogue() {
    if (!isOnline && !localMode) notify("You're offline. Showing the catalogue saved on this device.");
    void loadCatalogue({ background: products.length > 0 });
  }

  function handleCartClick() {
    const narrow = typeof window !== "undefined" && window.matchMedia?.("(max-width: 1023px)").matches;
    if (narrow) {
      setCartOpen(true);
      return;
    }
    const heading = document.getElementById("pos-cart-heading");
    heading?.scrollIntoView({ block: "nearest", behavior: "smooth" });
    heading?.focus();
  }

  function openSyncPanel() {
    setSyncMessage("");
    setSyncOpen(true);
  }

  function handleClearFilters() {
    setQuery("");
    setCategory("All");
  }

  return (
    <div className="pos-root">
      <PosHeader
        businessName={businessName}
        appName={appName}
        brandTagline={brandTagline}
        salespersonName={cashierName}
        roleLabel={localMode ? "Local preview" : roleLabel(access)}
        online={isOnline}
        syncing={syncing}
        pendingCount={pendingCount}
        failedCount={failedCount}
        localMode={localMode}
        cartCount={cartCount}
        onCartClick={handleCartClick}
        onSyncClick={openSyncPanel}
        onExit={onExit}
      />

      <div className="pos-body">
        <main className="pos-main">
          <PosCatalogue
            products={products}
            visibleProducts={visibleProducts}
            loading={productsLoading}
            refreshing={refreshing}
            error={productsError}
            source={source}
            cachedAt={cachedAt}
            online={isOnline}
            query={query}
            onQueryChange={setQuery}
            category={category}
            categories={categories}
            onCategoryChange={setCategory}
            cartQuantities={cart}
            currency={displayCurrency}
            onAddProduct={addProduct}
            onRefresh={handleRefreshCatalogue}
            canManageCatalogue={canManageCatalogue}
            onOpenManage={() => setManageOpen(true)}
            onClearFilters={handleClearFilters}
          />
          <footer className="pos-footnote">
            <span>{appName} POS</span>
            <span aria-hidden="true">·</span>
            <span>{footerNote}</span>
          </footer>
        </main>

        <PosCart
          open={cartOpen}
          onOpen={() => setCartOpen(true)}
          onClose={() => setCartOpen(false)}
          lines={cartLines}
          itemCount={cartCount}
          total={cartTotal}
          currency={displayCurrency}
          onChangeQty={changeQty}
          onRemove={removeLine}
          onClear={clearCart}
          onCheckout={openCheckout}
        />
      </div>

      <PosCheckout
        open={checkoutOpen}
        step={checkoutStep}
        lines={cartLines}
        itemCount={cartCount}
        total={cartTotal}
        currency={displayCurrency}
        paymentMethod={paymentMethod}
        allowMpesa={allowMpesa}
        onSelectMethod={handleSelectMethod}
        paymentReference={paymentReference}
        onReferenceChange={(value) => {
          setPaymentReference(value);
          if (checkoutError) setCheckoutError("");
        }}
        error={checkoutError}
        submitting={submitting}
        onClose={() => {
          if (!submitting) setCheckoutOpen(false);
        }}
        onBack={() => {
          setCheckoutError("");
          setCheckoutStep("payment");
        }}
        onContinue={continueCheckout}
        onConfirm={recordSale}
      />

      {completedSale && (
        <PosSuccess
          sale={completedSale}
          online={isOnline}
          syncing={syncing && completedSale.status === "pending"}
          onStartNext={startNextSale}
          onViewSales={() => {
            setCompletedSaleId(null);
            openSyncPanel();
          }}
          onRetry={() => handleRetrySale(completedSale.id)}
          retrying={retryingId === completedSale.id}
        />
      )}

      <PosSyncPanel
        open={syncOpen}
        onClose={() => setSyncOpen(false)}
        sales={localSales}
        pendingCount={pendingCount}
        failedCount={failedCount}
        syncing={syncing}
        online={isOnline}
        syncMessage={syncMessage}
        onSyncNow={handleManualSync}
        onRetrySale={handleRetrySale}
        retryingId={retryingId}
        localMode={localMode}
      />

      {canManageCatalogue && (
        <PosManagePanel
          open={manageOpen}
          onClose={() => setManageOpen(false)}
          products={products}
          currency={displayCurrency}
          online={isOnline}
          canUpload={!localMode}
          onSave={saveProductDetails}
          onUploadImage={handleUploadProductImage}
        />
      )}

      {toast && (
        <div className={`pos-toast tone-${toast.tone}`} role="status" aria-live="polite">
          {toast.tone === "error" ? <AlertCircle size={17} aria-hidden="true" /> : <CheckCircle2 size={17} aria-hidden="true" />}
          <span>{toast.message}</span>
        </div>
      )}
      <span className="sr-only" role="status" aria-live="polite">
        {announcement}
      </span>
    </div>
  );
}
