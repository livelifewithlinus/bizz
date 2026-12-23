import test from "node:test";
import assert from "node:assert/strict";
import { reverseProductSale } from "../src/lib/saleReversal.js";

const sale = {
  id: "local-sale",
  syncStatus: "synced",
  serverResult: { sale_id: "server-sale" },
};

test("reverses a server-confirmed sale through the guarded RPC", async () => {
  const calls = [];
  const client = { rpc: async (...args) => {
    calls.push(args);
    return { data: { status: "voided", reversal_id: "reversal-1" }, error: null };
  }};
  const result = await reverseProductSale({
    client, businessId: "business-1", sale, reason: "Customer cancellation",
    mutationId: "mutation-1",
  });
  assert.equal(result.data.status, "voided");
  assert.deepEqual(calls, [[
    "reverse_product_sale",
    {
      p_business: "business-1",
      p_sale: "server-sale",
      p_mutation_id: "mutation-1",
      p_reason: "Customer cancellation",
    },
  ]]);
});

test("offline reversals are blocked before making an RPC call", async () => {
  let called = false;
  await assert.rejects(reverseProductSale({
    client: { rpc: async () => { called = true; } },
    businessId: "business-1", sale, reason: "Correction", online: false,
  }), /Connect to the internet/);
  assert.equal(called, false);
});

test("unsynchronised sales cannot be reversed", async () => {
  await assert.rejects(reverseProductSale({
    client: { rpc: async () => ({ data: {}, error: null }) },
    businessId: "business-1",
    sale: { ...sale, syncStatus: "pending" },
    reason: "Correction",
  }), /confirmed by the server/);
});

test("missing reason is rejected and RPC errors are surfaced", async () => {
  const client = { rpc: async () => ({ data: null, error: new Error("Permission denied") }) };
  await assert.rejects(reverseProductSale({ client, businessId: "business-1", sale, reason: " " }), /reversal reason/);
  await assert.rejects(reverseProductSale({ client, businessId: "business-1", sale, reason: "Correction" }), /Permission denied/);
});
