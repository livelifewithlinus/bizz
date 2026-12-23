begin;
select plan(10);

select has_column('biztrack','sale_items','unit_cost_snapshot',
  'sale items keep an immutable cost snapshot');
select has_function('biztrack','create_product',
  array['uuid','uuid','uuid','text','text','text','numeric','numeric','numeric'],
  'product creation RPC accepts a stable client product and mutation id');
select has_function('biztrack','list_sales_products',array['uuid'],
  'workspace-scoped product list RPC exists');
select has_function('biztrack','post_product_sale',
  array['uuid','uuid','timestamp with time zone','jsonb','text'],
  'transactional product sale RPC exists');
select has_function('biztrack','product_sales_analytics',array['uuid','date','date'],
  'verified date-range analytics RPC exists');

select ok((select relrowsecurity from pg_class where oid='biztrack.products'::regclass),
  'product catalogue has row-level security enabled');
select ok((select relrowsecurity from pg_class where oid='biztrack.sales'::regclass),
  'sales have row-level security enabled');
select ok((select relrowsecurity from pg_class where oid='biztrack.inventory_movements'::regclass),
  'inventory movements have row-level security enabled');

select ok(not has_function_privilege('anon',
  'biztrack.post_product_sale(uuid,uuid,timestamptz,jsonb,text)','EXECUTE'),
  'anonymous users cannot execute sale posting');
select ok(has_function_privilege('authenticated',
  'biztrack.post_product_sale(uuid,uuid,timestamptz,jsonb,text)','EXECUTE'),
  'authenticated users can execute sale posting');

select * from finish();
rollback;
