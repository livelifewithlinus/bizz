const DB_NAME = "biztrack-pos";
const DB_VERSION = 1;
const PRODUCT_STORE = "products";
const SALE_STORE = "sales";

export const POS_DB_NAME = DB_NAME;
export const MPESA_REFERENCE_PATTERN = /^[A-Za-z0-9][A-Za-z0-9._/-]{0,63}$/;
export const MAX_LINE_QUANTITY = 999;

function openDb() {
  return new Promise((resolve, reject) => {
    const request = indexedDB.open(DB_NAME, DB_VERSION);
    request.onupgradeneeded = () => {
      const db = request.result;
      if (!db.objectStoreNames.contains(PRODUCT_STORE)) {
        const store = db.createObjectStore(PRODUCT_STORE, { keyPath: "key" });
        store.createIndex("businessId", "businessId");
      }
      if (!db.objectStoreNames.contains(SALE_STORE)) {
        const store = db.createObjectStore(SALE_STORE, { keyPath: "id" });
        store.createIndex("businessId", "businessId");
        store.createIndex("userWorkspace", ["businessId", "userId"]);
        store.createIndex("status", "status");
      }
    };
    request.onsuccess = () => resolve(request.result);
    request.onerror = () => reject(request.error);
    request.onblocked = () =>
      reject(new Error("POS local storage is blocked by another open tab. Close other BizTrack tabs and retry."));
  });
}

function requestResult(request) {
  return new Promise((resolve, reject) => {
    request.onsuccess = () => resolve(request.result);
    request.onerror = () => reject(request.error);
  });
}

function transactionDone(tx) {
  return new Promise((resolve, reject) => {
    tx.oncomplete = resolve;
    tx.onerror = () => reject(tx.error);
    tx.onabort = () => reject(tx.error || new Error("Local POS storage transaction was aborted."));
  });
}

export function roundMoney(value) {
  const number = Number(value);
  if (!Number.isFinite(number)) return 0;
  return Math.round((number + Number.EPSILON) * 10000) / 10000;
}

export function formatPosMoney(amount, currency = "KES") {
  const value = Number(amount) || 0;
  return new Intl.NumberFormat("en-KE", {
    style: "currency",
    currency: currency || "KES",
    minimumFractionDigits: Number.isInteger(value) ? 0 : 2,
    maximumFractionDigits: 2,
  }).format(value);
}

export function formatPosDateTime(iso) {
  const date = new Date(iso);
  if (Number.isNaN(date.getTime())) return "";
  return date.toLocaleString("en-KE", {
    day: "numeric",
    month: "short",
    year: "numeric",
    hour: "2-digit",
    minute: "2-digit",
  });
}

export function formatPosShortTime(iso) {
  const date = new Date(iso);
  if (Number.isNaN(date.getTime())) return "";
  return date.toLocaleString("en-KE", { day: "numeric", month: "short", hour: "2-digit", minute: "2-digit" });
}

export function transactionRefFor(id) {
  return String(id || "").replace(/-/g, "").slice(0, 8).toUpperCase();
}

const CATEGORY_IMAGES = [
  {
    image: "/pos/bakery.webp",
    words: ["bakery", "bread", "cake", "bun", "pastry", "croissant", "muffin", "cookie", "donut", "bagel", "scone"],
  },
  {
    image: "/pos/coffee.webp",
    words: ["drink", "beverage", "coffee", "tea", "latte", "cappuccino", "espresso", "juice", "water", "soda", "smoothie", "milk", "chai", "beer", "wine"],
  },
  {
    image: "/pos/food.webp",
    words: ["food", "snack", "sandwich", "burger", "pizza", "meal", "chips", "fries", "rice", "chicken", "salad", "wrap", "samosa", "lunch", "breakfast", "dinner"],
  },
  {
    image: "/pos/groceries.webp",
    words: ["grocery", "groceries", "fruit", "vegetable", "produce", "banana", "tomato", "flour", "sugar", "oil", "soap", "detergent"],
  },
  {
    image: "/pos/retail.webp",
    words: ["retail", "shirt", "clothing", "apparel", "shoe", "bag", "tote", "phone", "accessory", "cosmetic", "perfume", "book", "toy", "stationery", "hardware"],
  },
];

export function normalizeProductImageUrl(value) {
  if (typeof value !== "string") return null;
  const trimmed = value.trim();
  return /^https:\/\/[^\s"<>]+$/.test(trimmed) ? trimmed : null;
}

export function productImageFor(product) {
  // A picture uploaded by the Owner always wins over the category artwork.
  const uploaded = normalizeProductImageUrl(product?.imageUrl ?? product?.image_url);
  if (uploaded) return uploaded;
  const haystack = `${product?.category || ""} ${product?.name || ""}`.toLowerCase();
  for (const rule of CATEGORY_IMAGES) {
    if (rule.words.some((word) => haystack.includes(word))) return rule.image;
  }
  return "/pos/general.webp";
}

export function normalizePosProduct(row) {
  const priceSource = row?.selling_price ?? row?.price;
  const price = Number(priceSource);
  const stockSource = row?.stock_on_hand !== undefined ? row.stock_on_hand : row?.stock;
  const stock = stockSource === null || stockSource === undefined ? null : Number(stockSource);
  return {
    id: String(row?.id || ""),
    name: String(row?.name || "Unnamed product").trim(),
    sku: row?.sku ? String(row.sku).trim() : null,
    unit: row?.unit ? String(row.unit).trim() : "item",
    category: row?.category ? String(row.category).trim() || null : null,
    price: Number.isFinite(price) ? roundMoney(price) : 0,
    stock: Number.isFinite(stock) ? stock : null,
    isAvailable: row?.is_available !== undefined ? row.is_available !== false : row?.isAvailable !== false,
    isActive: row?.is_active !== undefined ? row.is_active !== false : row?.isActive !== false,
    imageUrl: normalizeProductImageUrl(row?.image_url ?? row?.imageUrl),
    updatedAt: row?.updated_at || row?.updatedAt || null,
  };
}

export function productCategoryLabel(product) {
  return product?.category?.trim() || "Other";
}

export function makeSaleSnapshot({
  businessId,
  userId,
  salespersonName,
  currency,
  lines,
  paymentMethod,
  paymentReference,
  occurredAt = new Date().toISOString(),
  initialStatus = "pending",
  makeId = () => crypto.randomUUID(),
}) {
  if (!businessId) throw new Error("A workspace is required to record a sale.");
  if (!Array.isArray(lines) || lines.length === 0) throw new Error("Add at least one product to the sale.");
  if (!["cash", "mpesa"].includes(paymentMethod)) throw new Error("Choose Cash or M-Pesa.");

  let reference = null;
  if (paymentMethod === "mpesa") {
    const trimmed = String(paymentReference || "").trim();
    if (trimmed && !MPESA_REFERENCE_PATTERN.test(trimmed)) {
      throw new Error("Enter a valid M-Pesa reference or leave it blank.");
    }
    reference = trimmed || null;
  }

  const snapshotLines = lines.map((line) => {
    const quantity = Number(line.quantity);
    const unitPrice = roundMoney(line.unitPrice);
    if (!Number.isInteger(quantity) || quantity <= 0) throw new Error("Each item needs a whole quantity above zero.");
    if (!Number.isFinite(unitPrice) || unitPrice <= 0) throw new Error("Each item needs a valid selling price.");
    return {
      productId: String(line.productId),
      name: String(line.name || "Unnamed product").trim(),
      category: line.category ? String(line.category).trim() : null,
      quantity,
      unitPrice,
      lineTotal: roundMoney(unitPrice * quantity),
    };
  });

  const total = roundMoney(snapshotLines.reduce((sum, line) => sum + line.lineTotal, 0));
  const itemCount = snapshotLines.reduce((sum, line) => sum + line.quantity, 0);
  const id = makeId();
  const mutationId = makeId();
  const soldAt = new Date(occurredAt).toISOString();

  return {
    id,
    mutationId,
    transactionRef: transactionRefFor(id),
    businessId,
    userId: userId || "local",
    salespersonName: salespersonName || "Salesperson",
    currency: currency || "KES",
    occurredAt: soldAt,
    createdAt: soldAt,
    lines: snapshotLines,
    itemCount,
    total,
    paymentMethod,
    paymentReference: reference,
    status: initialStatus,
    attempts: 0,
    lastError: null,
    syncedAt: null,
    serverResult: null,
    updatedAt: soldAt,
  };
}

export function saleToRpcPayload(sale) {
  return {
    p_business: sale.businessId,
    p_mutation_id: sale.mutationId,
    p_sale_id: sale.id,
    p_occurred_at: sale.occurredAt,
    p_lines: sale.lines.map((line) => ({
      product_id: line.productId,
      name: line.name,
      quantity: line.quantity,
      unit_price: line.unitPrice,
    })),
    p_payment_method: sale.paymentMethod,
    p_payment_reference: sale.paymentMethod === "mpesa" ? sale.paymentReference || null : null,
  };
}

export async function replaceCachedProducts(businessId, products) {
  if (!businessId) return [];
  const existing = await readCachedProductRows(businessId);
  const cachedAt = new Date().toISOString();
  const normalized = (products || []).map(normalizePosProduct).filter((product) => product.id);
  const db = await openDb();
  try {
    const tx = db.transaction(PRODUCT_STORE, "readwrite");
    const store = tx.objectStore(PRODUCT_STORE);
    for (const row of existing) store.delete(row.key);
    for (const product of normalized) {
      store.put({ ...product, key: `${businessId}:${product.id}`, businessId, cachedAt });
    }
    await transactionDone(tx);
    return normalized;
  } finally {
    db.close();
  }
}

async function readCachedProductRows(businessId) {
  if (!businessId) return [];
  const db = await openDb();
  try {
    const tx = db.transaction(PRODUCT_STORE, "readonly");
    const rows = await requestResult(tx.objectStore(PRODUCT_STORE).getAll());
    return rows.filter((row) => row.businessId === businessId);
  } finally {
    db.close();
  }
}

export async function readCachedProducts(businessId) {
  const rows = await readCachedProductRows(businessId);
  if (!rows.length) return { products: [], cachedAt: null };
  const cachedAt = rows.reduce((latest, row) => (row.cachedAt && row.cachedAt > latest ? row.cachedAt : latest), "");
  const products = rows
    .map(({ key, businessId: _businessId, cachedAt: _cachedAt, ...product }) => product)
    .sort((a, b) => Number(b.isAvailable) - Number(a.isAvailable) || a.name.localeCompare(b.name));
  return { products, cachedAt: cachedAt || null };
}

export async function queueLocalSale(sale) {
  if (!sale?.id || !sale?.businessId) throw new Error("A complete sale snapshot is required.");
  const db = await openDb();
  try {
    const tx = db.transaction(SALE_STORE, "readwrite");
    tx.objectStore(SALE_STORE).put(sale);
    await transactionDone(tx);
    return sale;
  } finally {
    db.close();
  }
}

export async function listLocalSales(businessId, userId) {
  if (!businessId) return [];
  const db = await openDb();
  try {
    const tx = db.transaction(SALE_STORE, "readonly");
    const rows = await requestResult(tx.objectStore(SALE_STORE).getAll());
    return rows
      .filter((sale) => sale.businessId === businessId && (!userId || sale.userId === userId))
      .sort((a, b) => String(b.createdAt).localeCompare(String(a.createdAt)));
  } finally {
    db.close();
  }
}

export async function getLocalSale(id) {
  if (!id) return null;
  const db = await openDb();
  try {
    const tx = db.transaction(SALE_STORE, "readonly");
    return (await requestResult(tx.objectStore(SALE_STORE).get(id))) || null;
  } finally {
    db.close();
  }
}

export async function updateLocalSale(id, patch) {
  const current = await getLocalSale(id);
  if (!current) return null;
  const updated = { ...current, ...patch, updatedAt: new Date().toISOString() };
  const db = await openDb();
  try {
    const tx = db.transaction(SALE_STORE, "readwrite");
    tx.objectStore(SALE_STORE).put(updated);
    await transactionDone(tx);
    return updated;
  } finally {
    db.close();
  }
}

export async function retryLocalSale(id, userId) {
  const sale = await getLocalSale(id);
  if (!sale || (userId && sale.userId !== userId)) throw new Error("Sale not found on this device.");
  if (sale.status !== "failed") throw new Error("Only sales that need attention can be retried.");
  return updateLocalSale(id, { status: "pending", lastError: null });
}

export function isTransientSyncError(error, isOnline = true) {
  const navigatorOnline = typeof navigator !== "undefined" && "onLine" in navigator ? navigator.onLine : true;
  if (isOnline === false || navigatorOnline === false) return true;
  const status = Number(error?.status || error?.statusCode || 0);
  if (status === 408 || status === 429 || status >= 500) return true;
  const code = String(error?.code || "");
  if (code === "PGRST202") return false;
  const message = error?.message || "";
  if (/network|fetch|timeout|offline|connection|temporar|load failed|abort/i.test(message)) return true;
  // A server error carrying a Postgres/PostgREST code is a real rejection, not
  // a connection failure, even when the transport omitted an HTTP status.
  if (code && !/^(PGRST0|NETWORK|ECONN)/i.test(code)) return false;
  return status === 0;
}

export function isAccessSyncError(error) {
  return /permission denied|workspace access denied|authentication required|signed-in account changed|jwt|not authorized|not allowed/i.test(
    error?.message || ""
  );
}

export function friendlySyncError(error) {
  const message = error?.message || "Synchronisation failed.";
  if (/Could not find the function|does not exist|schema cache|PGRST202/i.test(message)) {
    return "The POS sync service is not available on the server yet. This sale is safe on this device.";
  }
  if (/Failed to fetch|network|timeout|offline|connection|load failed/i.test(message)) {
    return "No connection. This sale is saved on this device and will sync automatically.";
  }
  if (/marked unavailable/i.test(message)) {
    return `${message}. Ask the Owner to make the product available, then retry.`;
  }
  if (/jwt|token|session/i.test(message)) {
    return "Your sign-in session needs refreshing. Sign in again, then retry the sync. This sale is safe on this device.";
  }
  if (/permission denied|workspace access denied|authentication required/i.test(message)) {
    return "Your account is not allowed to send this sale right now. It has been kept on this device.";
  }
  return message;
}

let activeSyncPromise = null;

export function syncPendingSales(options) {
  if (activeSyncPromise) return activeSyncPromise;
  activeSyncPromise = runSyncPendingSales(options).finally(() => {
    activeSyncPromise = null;
  });
  return activeSyncPromise;
}

async function runSyncPendingSales({ db, auth, businessId, userId, isOnline = true }) {
  if (!db || !auth) throw new Error("Cloud sync is not configured.");
  const navigatorOnline = typeof navigator !== "undefined" && "onLine" in navigator ? navigator.onLine : true;
  if (isOnline === false || navigatorOnline === false) {
    return { skipped: "offline", results: [] };
  }
  const session = await auth.getUser();
  if (session?.error) throw session.error;
  if (!session?.data?.user || session.data.user.id !== userId) {
    throw new Error("The signed-in account changed. Pending sales were kept on this device and were not uploaded.");
  }

  const pending = (await listLocalSales(businessId, userId))
    .filter((sale) => sale.status === "pending")
    .sort((a, b) => String(a.createdAt).localeCompare(String(b.createdAt)));

  const results = [];
  for (const sale of pending) {
    const currentSession = await auth.getUser();
    if (currentSession?.error) throw currentSession.error;
    if (!currentSession?.data?.user || currentSession.data.user.id !== sale.userId) {
      results.push({ saleId: sale.id, status: "blocked_identity" });
      break;
    }
    try {
      const { data, error } = await db.rpc("pos_post_sale", saleToRpcPayload(sale));
      if (error) throw error;
      const updated = await updateLocalSale(sale.id, {
        status: "synced",
        syncedAt: new Date().toISOString(),
        serverResult: data || null,
        lastError: null,
      });
      results.push({ saleId: sale.id, status: "synced", sale: updated });
    } catch (error) {
      const transient = isTransientSyncError(error, isOnline);
      const status = transient ? "pending" : "failed";
      const updated = await updateLocalSale(sale.id, {
        status,
        attempts: (sale.attempts || 0) + 1,
        lastError: friendlySyncError(error),
      });
      results.push({ saleId: sale.id, status, error, sale: updated });
      // Preserve order for transient/access failures; continue past item-level
      // validation failures so one unavailable product does not block others.
      if (transient || isAccessSyncError(error)) break;
    }
  }
  return { results };
}

export const POS_DEMO_PRODUCTS = [
  { id: "demo-iced-latte", name: "Iced Latte", sku: "LATTE", unit: "cup", category: "Drinks", selling_price: 280, stock_on_hand: 0, is_active: true, is_available: true },
  { id: "demo-hot-coffee", name: "Hot Coffee", sku: "COF", unit: "cup", category: "Drinks", selling_price: 150, stock_on_hand: 40, is_active: true, is_available: true },
  { id: "demo-mango-juice", name: "Fresh Mango Juice", sku: "JUICE", unit: "glass", category: "Drinks", selling_price: 200, stock_on_hand: 12, is_active: true, is_available: true },
  { id: "demo-sandwich", name: "Grilled Chicken Sandwich", sku: "SAND", unit: "plate", category: "Food", selling_price: 450, stock_on_hand: 8, is_active: true, is_available: true },
  { id: "demo-chips", name: "Masala Chips", sku: "CHIPS", unit: "plate", category: "Food", selling_price: 250, stock_on_hand: 0, is_active: true, is_available: true },
  { id: "demo-samosa", name: "Beef Samosa", sku: "SAM", unit: "piece", category: "Food", selling_price: 90, stock_on_hand: 25, is_active: true, is_available: true },
  { id: "demo-croissant", name: "Butter Croissant", sku: "CROIS", unit: "piece", category: "Bakery", selling_price: 180, stock_on_hand: 6, is_active: true, is_available: true },
  { id: "demo-cake-slice", name: "Chocolate Cake Slice", sku: "CAKE", unit: "slice", category: "Bakery", selling_price: 220, stock_on_hand: 4, is_active: true, is_available: true },
  { id: "demo-bananas", name: "Bananas", sku: "BAN", unit: "bunch", category: "Groceries", selling_price: 120, stock_on_hand: 15, is_active: true, is_available: true },
  { id: "demo-tomatoes", name: "Tomatoes 1kg", sku: "TOM", unit: "kg", category: "Groceries", selling_price: 140, stock_on_hand: 0, is_active: true, is_available: true },
  { id: "demo-tote", name: "Canvas Tote Bag", sku: "TOTE", unit: "piece", category: "Retail", selling_price: 850, stock_on_hand: 3, is_active: true, is_available: true },
  { id: "demo-tshirt", name: "Cotton T-Shirt", sku: "TEE", unit: "piece", category: "Retail", selling_price: 1200, stock_on_hand: 10, is_active: true, is_available: true },
  { id: "demo-seasonal-cake", name: "Seasonal Fruit Cake", sku: "FRUIT", unit: "loaf", category: "Bakery", selling_price: 650, stock_on_hand: 2, is_active: true, is_available: false },
];
