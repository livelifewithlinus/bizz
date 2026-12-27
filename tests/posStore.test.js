import test, { beforeEach } from "node:test";
import assert from "node:assert/strict";
import { IDBFactory } from "fake-indexeddb";

globalThis.indexedDB = new IDBFactory();
Object.defineProperty(globalThis.navigator, "onLine", { value: true, configurable: true, writable: true });

const {
  POS_DB_NAME,
  POS_DEMO_PRODUCTS,
  MPESA_REFERENCE_PATTERN,
  makeSaleSnapshot,
  saleToRpcPayload,
  replaceCachedProducts,
  readCachedProducts,
  queueLocalSale,
  listLocalSales,
  getLocalSale,
  retryLocalSale,
  syncPendingSales,
  normalizePosProduct,
  productImageFor,
  formatPosMoney,
  transactionRefFor,
  isTransientSyncError,
  friendlySyncError,
} = await import("../src/lib/posStore.js");

const BUSINESS_A = "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa";
const BUSINESS_B = "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb";
const USER_A = "11111111-1111-4111-8111-111111111111";
const USER_B = "22222222-2222-4222-8222-222222222222";

let idCounter = 0;
const makeId = () => `00000000-0000-4000-8000-${String(++idCounter).padStart(12, "0")}`;

const sampleLine = {
  productId: "p-latte",
  name: "Iced Latte",
  category: "Drinks",
  quantity: 2,
  unitPrice: 100.25,
};

function buildSale(overrides = {}) {
  return makeSaleSnapshot({
    businessId: BUSINESS_A,
    userId: USER_A,
    salespersonName: "Amina",
    currency: "KES",
    lines: [sampleLine],
    paymentMethod: "mpesa",
    paymentReference: "SFE4K2XYZ9",
    occurredAt: "2026-12-27T09:15:00.000Z",
    makeId,
    ...overrides,
  });
}

function makeMock({ user = USER_A, rpcImpl } = {}) {
  const calls = [];
  return {
    calls,
    db: {
      rpc: async (name, args) => {
        calls.push({ name, args });
        if (rpcImpl) return rpcImpl(name, args, calls.length);
        return { data: { sale_id: args.p_sale_id, transaction_reference: "ABC12345" }, error: null };
      },
    },
    auth: {
      getUser: async () => ({ data: { user: user ? { id: user } : null }, error: null }),
    },
  };
}

async function resetDatabase() {
  await new Promise((resolve, reject) => {
    const request = indexedDB.deleteDatabase(POS_DB_NAME);
    request.onsuccess = resolve;
    request.onerror = () => reject(request.error);
    request.onblocked = () => reject(new Error("IndexedDB delete was blocked."));
  });
}

beforeEach(async () => {
  idCounter = 0;
  globalThis.navigator.onLine = true;
  await resetDatabase();
});

test("catalogue cache is isolated per workspace and replaced on refresh", async () => {
  await replaceCachedProducts(BUSINESS_A, [
    { id: "p1", name: "Latte", selling_price: 100, category: "Drinks", stock_on_hand: 0, is_active: true, is_available: true },
    { id: "p2", name: "Cake", selling_price: 80, category: "Bakery", stock_on_hand: 2, is_active: true, is_available: false },
  ]);
  await replaceCachedProducts(BUSINESS_B, [
    { id: "p9", name: "Other Tea", selling_price: 70, category: "Drinks", stock_on_hand: 5, is_active: true, is_available: true },
  ]);

  const a = await readCachedProducts(BUSINESS_A);
  assert.equal(a.products.length, 2);
  assert.ok(a.cachedAt);
  assert.equal(a.products[0].name, "Latte");
  assert.equal(a.products[0].isAvailable, true);
  assert.equal(a.products[1].isAvailable, false);

  const b = await readCachedProducts(BUSINESS_B);
  assert.equal(b.products.length, 1);
  assert.equal(b.products[0].name, "Other Tea");

  await replaceCachedProducts(BUSINESS_A, [
    { id: "p3", name: "Samosa", selling_price: 90, category: "Food", stock_on_hand: 8, is_active: true, is_available: true },
  ]);
  const refreshed = await readCachedProducts(BUSINESS_A);
  assert.deepEqual(refreshed.products.map((p) => p.id), ["p3"]);
  assert.equal((await readCachedProducts(BUSINESS_B)).products.length, 1);
});

test("legacy product rows normalize with safe availability defaults and category", () => {
  const legacy = normalizePosProduct({
    id: "p1",
    name: "Legacy Bun",
    unit: "piece",
    selling_price: "150.5000",
    stock_on_hand: "3",
    is_active: true,
  });
  assert.equal(legacy.price, 150.5);
  assert.equal(legacy.category, null);
  assert.equal(legacy.isAvailable, true);
  assert.equal(legacy.stock, 3);

  const archived = normalizePosProduct({ id: "p2", name: "Old", selling_price: 10, is_active: false, is_available: true });
  assert.equal(archived.isActive, false);
});

test("category imagery maps from category or product name", () => {
  assert.equal(productImageFor({ name: "Iced Latte", category: "Drinks" }), "/pos/coffee.webp");
  assert.equal(productImageFor({ name: "Butter Croissant", category: null }), "/pos/bakery.webp");
  assert.equal(productImageFor({ name: "Grilled Chicken Sandwich", category: "Food" }), "/pos/food.webp");
  assert.equal(productImageFor({ name: "Tomatoes 1kg", category: "Groceries" }), "/pos/groceries.webp");
  assert.equal(productImageFor({ name: "Canvas Tote Bag", category: "Retail" }), "/pos/retail.webp");
  assert.equal(productImageFor({ name: "Mystery Item", category: null }), "/pos/general.webp");
  assert.ok(POS_DEMO_PRODUCTS.some((p) => p.is_available === false));
});

test("sale snapshot preserves names, prices, line totals, totals and payment reference", () => {
  const sale = buildSale();
  assert.equal(sale.lines[0].name, "Iced Latte");
  assert.equal(sale.lines[0].unitPrice, 100.25);
  assert.equal(sale.lines[0].quantity, 2);
  assert.equal(sale.lines[0].lineTotal, 200.5);
  assert.equal(sale.total, 200.5);
  assert.equal(sale.itemCount, 2);
  assert.equal(sale.paymentMethod, "mpesa");
  assert.equal(sale.paymentReference, "SFE4K2XYZ9");
  assert.equal(sale.occurredAt, "2026-12-27T09:15:00.000Z");
  assert.equal(sale.status, "pending");
  assert.equal(sale.transactionRef, transactionRefFor(sale.id));
  assert.match(sale.transactionRef, /^[0-9A-F]{8}$/);

  const payload = saleToRpcPayload(sale);
  assert.equal(payload.p_business, BUSINESS_A);
  assert.equal(payload.p_mutation_id, sale.mutationId);
  assert.equal(payload.p_sale_id, sale.id);
  assert.deepEqual(payload.p_lines, [
    { product_id: "p-latte", name: "Iced Latte", quantity: 2, unit_price: 100.25 },
  ]);
  assert.equal(payload.p_payment_method, "mpesa");
  assert.equal(payload.p_payment_reference, "SFE4K2XYZ9");
});

test("cash sales drop any stray reference and invalid input is rejected", () => {
  const cash = buildSale({ paymentMethod: "cash", paymentReference: "should-not-save" });
  assert.equal(cash.paymentReference, null);
  assert.equal(saleToRpcPayload(cash).p_payment_reference, null);

  assert.throws(() => buildSale({ lines: [] }), /at least one product/);
  assert.throws(() => buildSale({ paymentMethod: "card" }), /Cash or M-Pesa/);
  assert.throws(() => buildSale({ paymentReference: "bad ref!" }), /valid M-Pesa reference/);
  assert.throws(() => buildSale({ lines: [{ ...sampleLine, quantity: 1.5 }] }), /whole quantity/);
  assert.throws(() => buildSale({ lines: [{ ...sampleLine, unitPrice: 0 }] }), /valid selling price/);
  assert.ok(MPESA_REFERENCE_PATTERN.test("QK12-AB34.CD"));
});

test("queued sales survive as separate durable records across many sales", async () => {
  const first = buildSale();
  const second = buildSale({ paymentMethod: "cash", paymentReference: "" });
  await queueLocalSale(first);
  await queueLocalSale(second);

  const stored = await listLocalSales(BUSINESS_A, USER_A);
  assert.equal(stored.length, 2);
  assert.deepEqual(new Set(stored.map((s) => s.id)), new Set([first.id, second.id]));
  const reread = await getLocalSale(first.id);
  assert.equal(reread.lines[0].unitPrice, 100.25);
  assert.equal(reread.paymentReference, "SFE4K2XYZ9");
  assert.equal((await listLocalSales(BUSINESS_A, USER_B)).length, 0);
  assert.equal((await listLocalSales(BUSINESS_B, USER_A)).length, 0);
});

test("sync uploads a pending sale once with its original snapshot and marks it synced", async () => {
  const sale = buildSale();
  await queueLocalSale(sale);

  // Owner changes the catalogue price after the offline sale was captured.
  await replaceCachedProducts(BUSINESS_A, [
    { id: "p-latte", name: "Iced Latte Renamed", selling_price: 140, category: "Drinks", stock_on_hand: 0, is_active: true, is_available: true },
  ]);

  const mock = makeMock();
  const result = await syncPendingSales({ db: mock.db, auth: mock.auth, businessId: BUSINESS_A, userId: USER_A });
  assert.equal(result.results[0].status, "synced");
  assert.equal(mock.calls.length, 1);
  assert.equal(mock.calls[0].name, "pos_post_sale");
  assert.equal(mock.calls[0].args.p_mutation_id, sale.mutationId);
  assert.deepEqual(mock.calls[0].args.p_lines, [
    { product_id: "p-latte", name: "Iced Latte", quantity: 2, unit_price: 100.25 },
  ]);

  const stored = await getLocalSale(sale.id);
  assert.equal(stored.status, "synced");
  assert.ok(stored.syncedAt);
  assert.equal(stored.serverResult.sale_id, sale.id);
  assert.equal(stored.lines[0].unitPrice, 100.25);
  assert.equal(stored.total, 200.5);

  // Synced sales are never re-sent.
  const secondRun = await syncPendingSales({ db: mock.db, auth: mock.auth, businessId: BUSINESS_A, userId: USER_A });
  assert.equal(secondRun.results.length, 0);
  assert.equal(mock.calls.length, 1);
});

test("a transient failure stays pending, keeps the sale and retries the same mutation id", async () => {
  const sale = buildSale();
  await queueLocalSale(sale);
  let attempt = 0;
  const mock = makeMock({
    rpcImpl: async (_name, args) => {
      attempt += 1;
      if (attempt === 1) return { data: null, error: { status: 0, message: "Failed to fetch" } };
      return { data: { sale_id: args.p_sale_id }, error: null };
    },
  });

  await syncPendingSales({ db: mock.db, auth: mock.auth, businessId: BUSINESS_A, userId: USER_A });
  let stored = await getLocalSale(sale.id);
  assert.equal(stored.status, "pending");
  assert.equal(stored.attempts, 1);
  assert.match(stored.lastError, /No connection/i);
  assert.equal((await listLocalSales(BUSINESS_A, USER_A)).length, 1);

  await syncPendingSales({ db: mock.db, auth: mock.auth, businessId: BUSINESS_A, userId: USER_A });
  stored = await getLocalSale(sale.id);
  assert.equal(stored.status, "synced");
  assert.equal(mock.calls.length, 2);
  assert.equal(mock.calls[0].args.p_mutation_id, mock.calls[1].args.p_mutation_id);
  assert.equal(mock.calls[0].args.p_occurred_at, mock.calls[1].args.p_occurred_at);
});

test("a permanent server rejection is marked failed, is never discarded and can be retried", async () => {
  const sale = buildSale();
  await queueLocalSale(sale);
  let shouldFail = true;
  const mock = makeMock({
    rpcImpl: async (_name, args) => {
      if (shouldFail) {
        return { data: null, error: { code: "P0001", message: 'Product "Iced Latte" is marked unavailable' } };
      }
      return { data: { sale_id: args.p_sale_id }, error: null };
    },
  });

  await syncPendingSales({ db: mock.db, auth: mock.auth, businessId: BUSINESS_A, userId: USER_A });
  let stored = await getLocalSale(sale.id);
  assert.equal(stored.status, "failed");
  assert.match(stored.lastError, /marked unavailable/i);
  assert.equal((await listLocalSales(BUSINESS_A, USER_A)).length, 1);

  // Failed sales are not automatically resent.
  await syncPendingSales({ db: mock.db, auth: mock.auth, businessId: BUSINESS_A, userId: USER_A });
  assert.equal(mock.calls.length, 1);

  await retryLocalSale(sale.id, USER_A);
  shouldFail = false;
  await syncPendingSales({ db: mock.db, auth: mock.auth, businessId: BUSINESS_A, userId: USER_A });
  stored = await getLocalSale(sale.id);
  assert.equal(stored.status, "synced");
  assert.equal(stored.lastError, null);
  assert.equal(mock.calls.length, 2);
});

test("one unavailable product does not block other queued sales", async () => {
  idCounter = 100;
  const blocked = buildSale();
  const okay = buildSale({ paymentMethod: "cash", paymentReference: "" });
  await queueLocalSale(blocked);
  await queueLocalSale(okay);
  const mock = makeMock({
    rpcImpl: async (_name, args) => {
      if (args.p_sale_id === blocked.id) {
        return { data: null, error: { code: "P0001", message: 'Product "Iced Latte" is marked unavailable' } };
      }
      return { data: { sale_id: args.p_sale_id }, error: null };
    },
  });
  await syncPendingSales({ db: mock.db, auth: mock.auth, businessId: BUSINESS_A, userId: USER_A });
  assert.equal((await getLocalSale(blocked.id)).status, "failed");
  assert.equal((await getLocalSale(okay.id)).status, "synced");
});

test("identity change and offline state block upload without losing pending sales", async () => {
  const sale = buildSale();
  await queueLocalSale(sale);

  const wrongUser = makeMock({ user: USER_B });
  await assert.rejects(
    () => syncPendingSales({ db: wrongUser.db, auth: wrongUser.auth, businessId: BUSINESS_A, userId: USER_A }),
    /signed-in account changed/i
  );
  assert.equal(wrongUser.calls.length, 0);
  assert.equal((await getLocalSale(sale.id)).status, "pending");

  const offlineMock = makeMock();
  const offline = await syncPendingSales({
    db: offlineMock.db,
    auth: offlineMock.auth,
    businessId: BUSINESS_A,
    userId: USER_A,
    isOnline: false,
  });
  assert.equal(offline.skipped, "offline");
  assert.equal(offlineMock.calls.length, 0);
  assert.equal((await getLocalSale(sale.id)).status, "pending");
});

test("error classification and copy are salesperson-friendly", () => {
  assert.equal(isTransientSyncError({ status: 503 }), true);
  assert.equal(isTransientSyncError({ status: 0 }), true);
  assert.equal(isTransientSyncError({ code: "PGRST202", message: "Could not find the function" }), false);
  assert.equal(isTransientSyncError({ status: 400, message: 'Product "X" is marked unavailable' }), false);
  assert.match(friendlySyncError({ message: "Failed to fetch" }), /saved on this device/i);
  assert.match(friendlySyncError({ message: "Could not find the function biztrack.pos_post_sale" }), /not available on the server/i);
  assert.match(friendlySyncError({ message: 'Product "X" is marked unavailable' }), /Ask the Owner/i);
  assert.match(formatPosMoney(250, "KES").replace(/\u00a0/g, " "), /^Ks[hH] 250$/);
});
