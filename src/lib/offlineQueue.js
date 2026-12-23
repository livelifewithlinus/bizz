const DB_NAME = "biztrack-offline";
const DB_VERSION = 2;
const STORE = "outbox";

function openDb() {
  return new Promise((resolve, reject) => {
    const request = indexedDB.open(DB_NAME, DB_VERSION);
    request.onupgradeneeded = () => {
      const db = request.result;
      let store;
      if (!db.objectStoreNames.contains(STORE)) {
        store = db.createObjectStore(STORE, { keyPath: "mutationId" });
      } else {
        store = request.transaction.objectStore(STORE);
      }
      if (!store.indexNames.contains("status")) store.createIndex("status", "status");
      if (!store.indexNames.contains("createdAt")) store.createIndex("createdAt", "createdAt");
      if (!store.indexNames.contains("userWorkspace")) {
        store.createIndex("userWorkspace", ["userId", "businessId"], { unique: false });
      }
    };
    request.onsuccess = () => resolve(request.result);
    request.onerror = () => reject(request.error);
    request.onblocked = () => reject(new Error("BizTrack local storage upgrade is blocked by another open tab. Close other BizTrack tabs and retry."));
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
    tx.onabort = () => reject(tx.error || new Error("Local transaction was aborted."));
  });
}

function isTransient(error) {
  const status = Number(error?.status || error?.statusCode || 0);
  return !navigator.onLine || status === 0 || status >= 500 ||
    /network|fetch|timeout|offline|connection|temporar/i.test(error?.message || "");
}

export async function queueEntry(entry, businessId, userId) {
  if (!businessId || !userId) throw new Error("Sign in and choose a workspace before saving a cloud entry.");
  const db = await openDb();
  const mutationId = crypto.randomUUID();
  const recordId = crypto.randomUUID();
  const item = {
    mutationId,
    recordId,
    userId,
    businessId,
    payload: {
      id: recordId,
      business_id: businessId,
      entry_type: entry.type,
      title: entry.title.trim(),
      category: entry.category || "General",
      amount: entry.type === "activity" ? null : Number(entry.amount),
      currency_code: entry.currency || "KES",
      note: entry.note || null,
      occurred_at: entry.date || new Date().toISOString(),
    },
    status: "pending",
    attempts: 0,
    createdAt: new Date().toISOString(),
    updatedAt: new Date().toISOString(),
    lastError: null,
  };
  try {
    const tx = db.transaction(STORE, "readwrite");
    tx.objectStore(STORE).add(item);
    await transactionDone(tx);
    return item;
  } finally {
    db.close();
  }
}

export async function getQueuedEntries(userId) {
  if (!userId) return [];
  const db = await openDb();
  try {
    const tx = db.transaction(STORE, "readonly");
    const items = await requestResult(tx.objectStore(STORE).getAll());
    return items
      .filter(item => item.userId === userId)
      .sort((a, b) => a.createdAt.localeCompare(b.createdAt));
  } finally {
    db.close();
  }
}

export async function syncQueuedEntries(client, businessId, expectedUserId) {
  if (!client) throw new Error("Supabase is not configured.");
  if (!businessId || !expectedUserId) throw new Error("A signed-in user and workspace are required before synchronisation.");

  const { data: authData, error: authError } = await client.auth.getUser();
  if (authError) throw authError;
  if (!authData?.user || authData.user.id !== expectedUserId) {
    throw new Error("The signed-in account changed. Pending entries were kept on this device and were not uploaded.");
  }

  const pending = (await getQueuedEntries(expectedUserId))
    .filter(item => item.businessId === businessId && item.status === "pending");
  const results = [];

  for (const item of pending) {
    // Re-check identity before every request; never upload another account's outbox.
    const { data: currentAuth, error: currentAuthError } = await client.auth.getUser();
    if (currentAuthError) throw currentAuthError;
    if (!currentAuth?.user || currentAuth.user.id !== item.userId || item.userId !== expectedUserId) {
      results.push({ mutationId: item.mutationId, status: "blocked_identity" });
      break;
    }

    try {
      const { data, error } = await client.schema("biztrack").rpc("sync_entry", {
        p_mutation_id: item.mutationId,
        p_payload: item.payload,
      });
      if (error) throw error;
      await updateQueuedItem(item.mutationId, item.userId, {
        status: "synced",
        lastError: null,
        serverResult: data,
      });
      results.push({ mutationId: item.mutationId, status: "synced", data });
    } catch (error) {
      const transient = isTransient(error);
      const status = transient ? "pending" : "needs_attention";
      await updateQueuedItem(item.mutationId, item.userId, {
        status,
        attempts: (item.attempts || 0) + 1,
        lastError: error?.message || "Sync failed",
      });
      results.push({ mutationId: item.mutationId, status, error });
      // Preserve order; do not repeatedly submit a known permanent failure.
      break;
    }
  }
  return results;
}

export async function retryQueuedEntry(mutationId, userId) {
  if (!mutationId || !userId) throw new Error("Entry and account are required.");
  const db = await openDb();
  try {
    const tx = db.transaction(STORE, "readwrite");
    const store = tx.objectStore(STORE);
    const item = await requestResult(store.get(mutationId));
    if (!item || item.userId !== userId) throw new Error("Queued entry not found for this account.");
    if (item.status !== "needs_attention") throw new Error("Only entries requiring attention can be manually retried.");
    store.put({ ...item, status: "pending", lastError: null, updatedAt: new Date().toISOString() });
    await transactionDone(tx);
    return true;
  } finally {
    db.close();
  }
}

async function updateQueuedItem(mutationId, userId, patch) {
  const db = await openDb();
  try {
    const tx = db.transaction(STORE, "readwrite");
    const store = tx.objectStore(STORE);
    const current = await requestResult(store.get(mutationId));
    if (current && current.userId === userId) {
      store.put({ ...current, ...patch, updatedAt: new Date().toISOString() });
    }
    await transactionDone(tx);
  } finally {
    db.close();
  }
}

export async function removeSyncedQueueItems(userId) {
  if (!userId) return 0;
  const db = await openDb();
  try {
    const tx = db.transaction(STORE, "readwrite");
    const store = tx.objectStore(STORE);
    const items = await requestResult(store.getAll());
    let removed = 0;
    for (const item of items) {
      if (item.userId === userId && item.status === "synced") {
        store.delete(item.mutationId);
        removed += 1;
      }
    }
    await transactionDone(tx);
    return removed;
  } finally {
    db.close();
  }
}
