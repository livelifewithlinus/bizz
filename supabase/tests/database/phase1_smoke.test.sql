-- Structural security checks for the isolated BizTrack schema.
-- Run with: supabase test db
begin;
select plan(22);
select has_schema('biztrack','BizTrack has its own schema');
select has_schema('biztrack_private','internal authorization helpers are isolated');
select has_table('biztrack','businesses','business workspaces exist');
select has_table('biztrack','memberships','employee memberships exist');
select has_table('biztrack','invitations','invitation lifecycle records exist');
select has_table('biztrack','member_permissions','owner permission overrides exist');
select has_table('biztrack','entries','quick entries exist');
select has_table('biztrack','financial_reversals','financial reversals exist');
select has_table('biztrack','sync_receipts','idempotency receipts exist');
select has_table('biztrack','audit_logs','audit trail exists');
select ok((select relrowsecurity from pg_class where oid='biztrack.businesses'::regclass),'business RLS enabled');
select ok((select relrowsecurity from pg_class where oid='biztrack.memberships'::regclass),'membership RLS enabled');
select ok((select relrowsecurity from pg_class where oid='biztrack.invitations'::regclass),'invitation RLS enabled');
select ok((select relrowsecurity from pg_class where oid='biztrack.entries'::regclass),'entry RLS enabled');
select ok((select relrowsecurity from pg_class where oid='biztrack.financial_reversals'::regclass),'reversal RLS enabled');
select ok(not has_table_privilege('authenticated','biztrack.entries','INSERT'),'clients cannot directly insert financial entries');
select ok(not has_table_privilege('authenticated','biztrack.entries','UPDATE'),'clients cannot directly edit financial entries');
select ok(not has_table_privilege('authenticated','biztrack.financial_reversals','DELETE'),'clients cannot delete reversals');
select ok(not has_table_privilege('anon','biztrack.entries','SELECT'),'anonymous users cannot read entries');
select ok(has_function_privilege('authenticated','biztrack.sync_entry(uuid,jsonb)','EXECUTE'),'authenticated sync RPC is executable');
select ok(has_function_privilege('authenticated','biztrack.accept_invitation(text)','EXECUTE'),'authenticated invitation acceptance is executable');
select ok(not has_function_privilege('anon','biztrack.sync_entry(uuid,jsonb)','EXECUTE'),'anonymous sync RPC is blocked');
select * from finish();
rollback;
