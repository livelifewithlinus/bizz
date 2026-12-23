const DB_NAME = "biztrack-offline";
const DB_VERSION = 1;
const STORE = "outbox";

function openDb() {
  return new Promise((resolve, reject) => {
    const request = indexedDB.open(DB_NAME, DB_VERSION);
    request.onupgradeneeded = () => {
      const db = request.result;
      if (!db.objectStoreNames.contains(STORE)) {
        const store = db.createObjectStore(STORE, { keyPath: "mutationId" });
        store.createIndex("status", "status");
        store.createIndex("createdAt", "createdAt");
      }
    };
    request.onsuccess = () => resolve(request.result);
    request.onerror = () => reject(request.error);
  });
}

function requestResult(request) {
  return new Promise((resolve, reject) => {
    request.onsuccess = () => resolve(request.result);
    request.onerror = () => reject(request.error);
  });
}

export async function queueEntry(entry, businessId) {
  if (!businessId) throw new Error("Choose a workspace before saving a cloud entry.");
  const db = await openDb();
  const mutationId = crypto.randomUUID();
  const recordId = crypto.randomUUID();
  const item = {
    mutationId,
    recordId,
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
    lastError: null,
  };
  const tx = db.transaction(STORE, "readwrite");
  tx.objectStore(STORE).add(item);
  await new Promise((resolve, reject) => {
    tx.oncomplete = resolve;
    tx.onerror = () => reject(tx.error);
    tx.onabort = () => reject(tx.error);
  });
  db.close();
  return item;
}

export async function getQueuedEntries() {
  const db = await openDb();
  const tx = db.transaction(STORE, "readonly");
  const items = await requestResult(tx.objectStore(STORE).getAll());
  db.close();
  return items.sort((a, b) => a.createdAt.localeCompare(b.createdAt));
}

export async function syncQueuedEntries(client, businessId) {
  if (!client) throw new Error("Supabase is not configured.");
  const pending = (await getQueuedEntries()).filter(x => x.businessId === businessId && x.status !== "synced");
  const results = [];
  for (const item of pending) {
    try {
      const { data, error } = await client.schema("biztrack").rpc("sync_entry", {
        p_mutation_id: item.mutationId,
        p_payload: item.payload,
      });
      if (error) throw error;
      await updateQueuedItem(item.mutationId, { status: "synced", lastError: null, serverResult: data });
      results.push({ mutationId: item.mutationId, status: "synced", data });
    } catch (error) {
      await updateQueuedItem(item.mutationId, {
        status: "pending",
        attempts: item.attempts + 1,
        lastError: error?.message || "Sync failed",
      });
      results.push({ mutationId: item.mutationId, status: "pending", error });
      // Preserve ordering. A later record may depend on this one.
      break;
    }
  }
  return results;
}

async function updateQueuedItem(mutationId, patch) {
  const db = await openDb();
  const tx = db.transaction(STORE, "readwrite");
  const store = tx.objectStore(STORE);
  const current = await requestResult(store.get(mutationId));
  if (current) store.put({ ...current, ...patch, updatedAt: new Date().toISOString() });
  await new Promise((resolve, reject) => {
    tx.oncomplete = resolve;
    tx.onerror = () => reject(tx.error);
    tx.onabort = () => reject(tx.error);
  });
  db.close();
}

export async function removeSyncedQueueItems() {
  const db = await openDb();
  const tx = db.transaction(STORE, "readwrite");
  const store = tx.objectStore(STORE);
  const items = await requestResult(store.getAll());
  for (const item of items) if (item.status === "synced") store.delete(item.mutationId);
  await new Promise((resolve, reject) => {
    tx.oncomplete = resolve;
    tx.onerror = () => reject(tx.error);
    tx.onabort = () => reject(tx.error);
  });
  db.close();
}
