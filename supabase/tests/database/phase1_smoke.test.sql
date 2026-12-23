-- pgTAP security smoke tests. Run with: supabase test db
begin;
select plan(8);
select has_table('public','businesses','businesses table exists');
select has_table('public','sales','sales table exists');
select has_table('public','payments','payments table exists');
select has_table('public','inventory_movements','inventory movements exist');
select has_table('public','form_versions','form versions exist');
select has_table('public','audit_logs','audit logs exist');
select ok((select relrowsecurity from pg_class where oid='public.sales'::regclass),'sales RLS enabled');
select ok((select relrowsecurity from pg_class where oid='public.invitations'::regclass),'invitations RLS enabled');
select * from finish();
rollback;
