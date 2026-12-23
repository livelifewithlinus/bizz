export async function reverseProductSale({ client, businessId, sale, reason, online = true, mutationId = crypto.randomUUID() }) {
  if (!online) throw new Error("Connect to the internet before reversing a sale.");
  if (!client || !businessId) throw new Error("A signed-in workspace is required.");
  if (!sale || sale.syncStatus !== "synced" || !sale.serverResult?.sale_id) {
    throw new Error("Only a sale confirmed by the server can be reversed.");
  }
  if (sale.reversed) throw new Error("This sale has already been reversed.");
  const cleanReason = String(reason || "").trim();
  if (!cleanReason || cleanReason.length > 500) {
    throw new Error("Enter a reversal reason of 1–500 characters.");
  }

  const { data, error } = await client.rpc("reverse_product_sale", {
    p_business: businessId,
    p_sale: sale.serverResult.sale_id,
    p_mutation_id: mutationId,
    p_reason: cleanReason,
  });
  if (error) throw error;
  return { data, mutationId };
}
