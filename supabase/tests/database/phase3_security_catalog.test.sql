begin;
select plan(13);

select is((select count(*) from pg_class c
 join pg_namespace n on n.oid=c.relnamespace
 where n.nspname='biztrack' and c.relkind in ('r','p') and not c.relrowsecurity),
 0::bigint,'RLS is enabled on every BizTrack table');

select is((select count(*) from pg_class c
 join pg_namespace n on n.oid=c.relnamespace
 where n.nspname='biztrack' and c.relkind in ('r','p')
 and (has_table_privilege('authenticated',c.oid,'SELECT')
   or has_table_privilege('authenticated',c.oid,'INSERT')
   or has_table_privilege('authenticated',c.oid,'UPDATE')
   or has_table_privilege('authenticated',c.oid,'DELETE'))
 and not exists(select 1 from pg_policy pol where pol.polrelid=c.oid)),
 0::bigint,'every BizTrack table exposed to authenticated has an explicit RLS policy');

select is((select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace
 where n.nspname in ('biztrack','biztrack_private') and p.prosecdef
 and (p.proconfig is null or not exists(
   select 1 from unnest(p.proconfig) cfg where cfg like 'search_path=%'))),
 0::bigint,'every SECURITY DEFINER function pins its search_path');

select is((select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace
 where n.nspname in ('biztrack','biztrack_private') and p.prosecdef
 and has_function_privilege('anon',p.oid,'EXECUTE')),
 0::bigint,'no SECURITY DEFINER function is executable by anon');

select is((select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace
 cross join lateral aclexplode(coalesce(p.proacl,acldefault('f',p.proowner))) a
 where n.nspname in ('biztrack','biztrack_private') and p.prosecdef
 and a.grantee=0 and a.privilege_type='EXECUTE'),
 0::bigint,'no SECURITY DEFINER function is executable by PUBLIC');

select ok(not has_schema_privilege('anon','biztrack','USAGE'),
 'anonymous role cannot use the BizTrack schema');

select ok(has_function_privilege('authenticated',
 'biztrack.record_inventory_movement(uuid,uuid,uuid,text,numeric,text,text)','EXECUTE'),
 'authenticated users can call the guarded inventory movement RPC');

select ok(has_function_privilege('authenticated',
 'biztrack.reverse_product_sale(uuid,uuid,uuid,text)','EXECUTE'),
 'authenticated users can call the guarded product sale reversal RPC');

select ok(has_function_privilege('authenticated',
 'biztrack.list_product_sales(uuid,integer)','EXECUTE')
 and not has_function_privilege('anon',
 'biztrack.list_product_sales(uuid,integer)','EXECUTE'),
 'sales history RPC is authenticated-only');

select ok(not has_table_privilege('anon','biztrack.inventory_movements','SELECT')
 and not has_table_privilege('anon','biztrack.inventory_movements','INSERT')
 and not has_table_privilege('anon','biztrack.inventory_movements','UPDATE')
 and not has_table_privilege('anon','biztrack.inventory_movements','DELETE'),
 'anonymous users have no inventory ledger table privileges');

select ok(not has_table_privilege('authenticated','biztrack.sync_receipts','INSERT')
 and not has_table_privilege('authenticated','biztrack.sync_receipts','UPDATE')
 and not has_table_privilege('authenticated','biztrack.sync_receipts','DELETE'),
 'sync receipts cannot be forged or modified directly by clients');

select ok(
 not has_table_privilege('authenticated','biztrack.inventory_movements','INSERT')
 and not has_table_privilege('authenticated','biztrack.inventory_movements','UPDATE')
 and not has_table_privilege('authenticated','biztrack.inventory_movements','DELETE')
 and not has_table_privilege('authenticated','biztrack.sales','INSERT')
 and not has_table_privilege('authenticated','biztrack.sales','UPDATE')
 and not has_table_privilege('authenticated','biztrack.sales','DELETE')
 and not has_table_privilege('authenticated','biztrack.sale_items','INSERT')
 and not has_table_privilege('authenticated','biztrack.sale_items','UPDATE')
 and not has_table_privilege('authenticated','biztrack.sale_items','DELETE'),
 'authenticated clients cannot directly mutate stock ledger, sales or sale lines');

select ok(
 not has_table_privilege('authenticated','biztrack.products','SELECT')
 and not has_table_privilege('authenticated','biztrack.sale_items','SELECT'),
 'authenticated clients cannot directly read product costs or immutable sale-line cost snapshots');

select * from finish();
rollback;
