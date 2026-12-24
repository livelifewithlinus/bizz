-- BizTrack Phase 3: restore owner-scoped read access and remove inherited function execution.
-- This migration only touches the dedicated BizTrack schemas.
begin;

-- Audit history is exposed to workspace owners/reports readers by the existing audit_read RLS policy.
-- The earlier role-management migration revoked the table grant, which made the UI and tests fail
-- before RLS could evaluate the row-level policy.
grant select on biztrack.audit_logs to authenticated;
-- The role editor reads role permission assignments through the tenant-scoped RLS policy.
grant select on biztrack.role_permissions to authenticated;

-- Raw sale lines contain immutable unit-cost snapshots. Keep direct table SELECT revoked
-- for every client, including owners; authorized history is exposed through guarded RPCs.

-- New functions created by later migrations inherit PostgreSQL's default EXECUTE grant to PUBLIC.
-- Remove inherited anonymous/public execution across BizTrack while preserving explicit grants
-- already made to authenticated RPC callers in earlier migrations.
revoke all on all functions in schema biztrack, biztrack_private from public, anon;

-- Private-schema helpers are used by RLS policies and guarded RPCs. They return authorization
-- predicates or are trigger-only functions; they are not exposed to anonymous callers.
grant execute on all functions in schema biztrack_private to authenticated;

commit;
