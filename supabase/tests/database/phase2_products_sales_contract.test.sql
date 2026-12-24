begin;
select plan(21);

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


-- End-to-end transactional sale, idempotency, cost snapshot and stock validation.
insert into auth.users(id,aud,role,email,encrypted_password,email_confirmed_at,raw_app_meta_data,raw_user_meta_data,created_at,updated_at)
values ('50000000-0000-4000-8000-000000000001','authenticated','authenticated',
 'phase2-owner@biztrack.test','',now(),'{}','{}',now(),now());

create temp table phase2_fixture(
 business_id uuid, product_id uuid, product_two_id uuid, sale_result jsonb, duplicate_result jsonb, stock_on_hand numeric
);
grant select,insert,update on pg_temp.phase2_fixture to authenticated;

select set_config('request.jwt.claim.sub','50000000-0000-4000-8000-000000000001',true);
select set_config('request.jwt.claims','{"sub":"50000000-0000-4000-8000-000000000001","role":"authenticated","email":"phase2-owner@biztrack.test"}',true);
set local role authenticated;
insert into phase2_fixture(business_id)
select biztrack.create_business('Phase 2 Test Workspace',null,'KES','Africa/Nairobi');
select biztrack.set_inventory_enabled((select business_id from phase2_fixture),true);
update phase2_fixture set product_id=biztrack.create_product(
 business_id,
 '60000000-0000-4000-8000-000000000001',
 '70000000-0000-4000-8000-000000000001',
 'Test Product','TEST-001','item',50,20,10
);
update phase2_fixture set sale_result=biztrack.post_product_sale(
 business_id,
 '80000000-0000-4000-8000-000000000001',
 '2026-12-23T12:00:00Z'::timestamptz,
 jsonb_build_array(jsonb_build_object('product_id',product_id,'quantity',3)),
 'Phase 2 test sale'
);
update phase2_fixture set duplicate_result=biztrack.post_product_sale(
 business_id,
 '80000000-0000-4000-8000-000000000001',
 '2026-12-23T12:00:00Z'::timestamptz,
 jsonb_build_array(jsonb_build_object('product_id',product_id,'quantity',3)),
 'Phase 2 test sale'
);
update phase2_fixture set stock_on_hand=(
 select stock_on_hand from biztrack.list_sales_products(business_id) where id=product_id
);
select is((select (sale_result->>'revenue')::numeric from phase2_fixture),150::numeric,
 'server derives revenue from catalogue price');
select is((select (sale_result->>'gross_profit')::numeric from phase2_fixture),90::numeric,
 'server derives gross profit from immutable product cost');
select is((select stock_on_hand from phase2_fixture),7::numeric,
 'sale posting reduces stock through the movement ledger');
select is((select sale_result->>'sale_id' from phase2_fixture),
 (select duplicate_result->>'sale_id' from phase2_fixture),
 'identical sale retry returns the original sale');
select is((select count(*) from biztrack.sales where business_id=(select business_id from phase2_fixture)),
 1::bigint,'idempotent retry creates only one sale');
select is((
  select (line_record.value->>'unit_cost')::numeric
  from jsonb_array_elements(biztrack.list_product_sales((select business_id from phase2_fixture),50)) as sale_record(value)
  cross join lateral jsonb_array_elements(sale_record.value->'lines') as line_record(value)
  where sale_record.value->>'sale_id'=(select sale_result->>'sale_id' from phase2_fixture)
  limit 1
),20::numeric,'owner-authorized sales history preserves the unit cost snapshot');
select throws_ok($test$select biztrack.post_product_sale(
 (select business_id from phase2_fixture),
 '80000000-0000-4000-8000-000000000001',
 '2026-12-23T12:00:00Z'::timestamptz,
 jsonb_build_array(jsonb_build_object('product_id',(select product_id from phase2_fixture),'quantity',4)),
 'Phase 2 test sale')$test$,
 'P0001','Mutation ID reused with different payload','sale mutation collision is rejected');
select throws_ok($test$select biztrack.post_product_sale(
 (select business_id from phase2_fixture),
 '80000000-0000-4000-8000-000000000002',
 '2026-12-23T12:01:00Z'::timestamptz,
 jsonb_build_array(jsonb_build_object('product_id',(select product_id from phase2_fixture),'quantity',8)),
 'Oversell attempt')$test$,
 'P0001','Insufficient stock for Test Product','sale cannot oversell stock');

-- A multi-product sale must be atomic: failure on the second line rolls back the first line.
update phase2_fixture set product_two_id=biztrack.create_product(
 business_id,
 '60000000-0000-4000-8000-000000000002',
 '70000000-0000-4000-8000-000000000002',
 'Atomicity Product','ATOMIC-002','item',75,30,1
);
select throws_ok($test$select biztrack.post_product_sale(
 (select business_id from phase2_fixture),
 '80000000-0000-4000-8000-000000000003',
 '2026-12-23T12:02:00Z'::timestamptz,
 jsonb_build_array(
   jsonb_build_object('product_id',(select product_id from phase2_fixture),'quantity',1),
   jsonb_build_object('product_id',(select product_two_id from phase2_fixture),'quantity',2)
 ),
 'Atomic multi-product sale')$test$,
 'P0001','Insufficient stock for Atomicity Product',
 'multi-product sale fails when any line is short of stock');
select is((select count(*) from biztrack.sales where business_id=(select business_id from phase2_fixture)),
 1::bigint,'failed multi-product sale creates no partial sale');
select is((select stock_on_hand from biztrack.list_sales_products((select business_id from phase2_fixture))
 where id=(select product_id from phase2_fixture)),
 7::numeric,'failed multi-product sale leaves earlier product stock unchanged');
reset role;

select * from finish();
rollback;
