import test, { beforeEach } from "node:test";
import assert from "node:assert/strict";
import { IDBFactory } from "fake-indexeddb";

globalThis.indexedDB = new IDBFactory();
Object.defineProperty(globalThis.navigator, "onLine", { value: true, configurable: true, writable: true });

const {
  queueEntry,
  getQueuedEntries,
  syncQueuedEntries,
  retryQueuedEntry,
} = await import("../src/lib/offlineQueue.js");

const BUSINESS_ID = "business-phase3";
const USER_A = "user-phase3-a";
const USER_B = "user-phase3-b";

async function resetDatabase() {
  await new Promise((resolve, reject) => {
    const request = indexedDB.deleteDatabase("biztrack-offline");
    request.onsuccess = resolve;
    request.onerror = () => reject(request.error);
    request.onblocked = () => reject(new Error("IndexedDB delete was blocked."));
  });
}

beforeEach(async () => {
  await resetDatabase();
});

function mockClient(userId, rpc) {
  return {
    auth: {
      getUser: async () => ({ data: { user: userId ? { id: userId } : null }, error: null }),
    },
    schema: () => ({
      rpc: rpc || (async () => ({ data: { accepted: true }, error: null })),
    }),
  };
}

test("queue requires an authenticated user and workspace", async () => {
  await assert.rejects(
    queueEntry({ type: "sale", title: "Counter sale", amount: 100 }, BUSINESS_ID),
    /Sign in and choose a workspace/,
  );
});

test("queue records are isolated by authenticated user", async () => {
  await queueEntry({ type: "sale", title: "A sale", amount: 100 }, BUSINESS_ID, USER_A);
  await queueEntry({ type: "sale", title: "B sale", amount: 200 }, BUSINESS_ID, USER_B);

  const a = await getQueuedEntries(USER_A);
  const b = await getQueuedEntries(USER_B);
  assert.equal(a.length, 1);
  assert.equal(b.length, 1);
  assert.equal(a[0].userId, USER_A);
  assert.equal(b[0].userId, USER_B);
});

test("account mismatch blocks sync without sending or changing the pending record", async () => {
  const item = await queueEntry({ type: "sale", title: "A sale", amount: 100 }, BUSINESS_ID, USER_A);
  let calls = 0;
  const client = mockClient(USER_B, async () => {
    calls += 1;
    return { data: {}, error: null };
  });

  await assert.rejects(syncQueuedEntries(client, BUSINESS_ID, USER_A), /account changed/);
  assert.equal(calls, 0);
  const [stored] = await getQueuedEntries(USER_A);
  assert.equal(stored.mutationId, item.mutationId);
  assert.equal(stored.status, "pending");
});

test("sync submits only the current user's entries and marks accepted entries synced", async () => {
  const a = await queueEntry({ type: "sale", title: "A sale", amount: 100 }, BUSINESS_ID, USER_A);
  await queueEntry({ type: "sale", title: "B sale", amount: 200 }, BUSINESS_ID, USER_B);
  const calls = [];
  const client = mockClient(USER_A, async (_name, args) => {
    calls.push(args.p_mutation_id);
    return { data: { accepted: true }, error: null };
  });

  const result = await syncQueuedEntries(client, BUSINESS_ID, USER_A);
  assert.deepEqual(calls, [a.mutationId]);
  assert.equal(result[0].status, "synced");
  assert.equal((await getQueuedEntries(USER_A))[0].status, "synced");
  assert.equal((await getQueuedEntries(USER_B))[0].status, "pending");
});

test("permanent sync failures require attention and are not automatically retried", async () => {
  const item = await queueEntry({ type: "sale", title: "A sale", amount: 100 }, BUSINESS_ID, USER_A);
  let calls = 0;
  const client = mockClient(USER_A, async () => {
    calls += 1;
    return { data: null, error: { message: "Permission denied", status: 403 } };
  });

  const first = await syncQueuedEntries(client, BUSINESS_ID, USER_A);
  assert.equal(first[0].status, "needs_attention");
  assert.equal((await getQueuedEntries(USER_A))[0].status, "needs_attention");

  const second = await syncQueuedEntries(client, BUSINESS_ID, USER_A);
  assert.equal(second.length, 0);
  assert.equal(calls, 1);
  await assert.rejects(retryQueuedEntry(item.mutationId, USER_B), /not found for this account/);
  await retryQueuedEntry(item.mutationId, USER_A);
  assert.equal((await getQueuedEntries(USER_A))[0].status, "pending");
});
