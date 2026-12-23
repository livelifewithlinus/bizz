-- BizTrack Phase 3 security hardening: prevent direct exposure of catalogue cost and sale-line cost snapshots.
-- Clients must use guarded RPCs: list_sales_products masks cost_price according to permissions,
-- while analytics exposes only authorized aggregates. SECURITY DEFINER RPCs retain server access.
begin;
revoke select on biztrack.products from anon, authenticated;
revoke select on biztrack.sale_items from anon, authenticated;
commit;
