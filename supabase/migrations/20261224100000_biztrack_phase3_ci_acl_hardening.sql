-- BizTrack Phase 3: restore owner-scoped read access and remove inherited function execution.
-- This migration only touches the dedicated BizTrack schemas.
begin;

-- Audit history is exposed to workspace owners/reports readers by the existing audit_read RLS policy.
-- The earlier role-management migration revoked the table grant, which made the UI and tests fail
-- before RLS could evaluate the row-level policy.
grant select on biztrack.audit_logs to authenticated;

-- Raw sale lines contain immutable unit-cost snapshots. Only workspace owners may read them
-- directly; employees continue to use permission-filtered analytics/history RPCs.
grant select on biztrack.sale_items to authenticated;
drop policy if exists sale_items_read on biztrack.sale_items;
drop policy if exists sale_items_owner_read on biztrack.sale_items;
create policy sale_items_owner_read
  on biztrack.sale_items
  for select
  to authenticated
  using (biztrack_private.is_owner(business_id));

-- New functions created by later migrations inherit PostgreSQL's default EXECUTE grant to PUBLIC.
-- Remove inherited anonymous/public execution across BizTrack while preserving explicit grants
-- already made to authenticated RPC callers in earlier migrations.
revoke all on all functions in schema biztrack, biztrack_private from public, anon;

-- Private-schema helpers are used by RLS policies and guarded RPCs. They return authorization
-- predicates or are trigger-only functions; they are not exposed to anonymous callers.
grant execute on all functions in schema biztrack_private to authenticated;

commit;
