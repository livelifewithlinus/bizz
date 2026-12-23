begin;
select plan(22);

select has_function('biztrack','record_inventory_movement',
 array['uuid','uuid','uuid','text','numeric','text','text'],
 'inventory changes use a validated RPC');
select has_function('biztrack','reverse_product_sale',
 array['uuid','uuid','uuid','text'],
 'product sale reversal RPC exists');
select ok(not has_table_privilege('authenticated','biztrack.inventory_movements','INSERT'),
 'authenticated clients cannot insert inventory ledger rows directly');
select ok(not has_table_privilege('authenticated','biztrack.inventory_movements','UPDATE'),
 'authenticated clients cannot update inventory ledger rows directly');
select ok(not has_table_privilege('authenticated','biztrack.sales','INSERT')
 and not has_table_privilege('authenticated','biztrack.sales','UPDATE')
 and not has_table_privilege('authenticated','biztrack.sales','DELETE'),
 'product sales cannot be inserted, edited or deleted directly by clients');
select ok(not has_table_privilege('authenticated','biztrack.sale_items','INSERT')
 and not has_table_privilege('authenticated','biztrack.sale_items','UPDATE')
 and not has_table_privilege('authenticated','biztrack.sale_items','DELETE'),
 'product sale lines cannot be inserted, edited or deleted directly by clients');
select ok(not has_function_privilege('anon',
 'biztrack.record_inventory_movement(uuid,uuid,uuid,text,numeric,text,text)','EXECUTE'),
 'anonymous users cannot record inventory movements');
select ok(not has_function_privilege('anon',
 'biztrack.reverse_product_sale(uuid,uuid,uuid,text)','EXECUTE'),
 'anonymous users cannot reverse product sales');
select is((select count(*) from pg_tables t
 join pg_namespace n on n.nspname=t.schemaname
 join pg_class c on c.relname=t.tablename and c.relnamespace=n.oid
 where t.schemaname='biztrack' and not c.relrowsecurity),0::bigint,
 'every BizTrack table has row-level security enabled');
select is((select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace
 where n.nspname in ('biztrack','biztrack_private') and p.prosecdef
 and has_function_privilege('anon',p.oid,'EXECUTE')),0::bigint,
 'no BizTrack SECURITY DEFINER function is executable by anon');

insert into auth.users(id,aud,role,email,encrypted_password,email_confirmed_at,raw_app_meta_data,raw_user_meta_data,created_at,updated_at)
values ('95000000-0000-4000-8000-000000000001','authenticated','authenticated',
 'phase3-inventory-owner@biztrack.test','',now(),'{}','{}',now(),now());

create temp table phase3_inventory_fixture(
 business_id uuid, product_id uuid, sale_id uuid, reversal jsonb, replay jsonb, movement jsonb, movement_replay jsonb, pre_analytics jsonb, analytics jsonb
);
grant select,insert,update on pg_temp.phase3_inventory_fixture to authenticated;

select set_config('request.jwt.claim.sub','95000000-0000-4000-8000-000000000001',true);
select set_config('request.jwt.claims','{"sub":"95000000-0000-4000-8000-000000000001","role":"authenticated","email":"phase3-inventory-owner@biztrack.test"}',true);
set local role authenticated;
insert into phase3_inventory_fixture(business_id)
select biztrack.create_business('Phase 3 Inventory Test',null,'KES','Africa/Nairobi');
select biztrack.set_inventory_enabled((select business_id from phase3_inventory_fixture),true);
update phase3_inventory_fixture set product_id=biztrack.create_product(
 business_id,
 '96000000-0000-4000-8000-000000000001',
 '97000000-0000-4000-8000-000000000001',
 'Reversal Test Product','P3-REV-001','item',100,60,10
);
update phase3_inventory_fixture set movement=biztrack.record_inventory_movement(
 business_id,product_id,'98000000-0000-4000-8000-000000000001',
 'received',5,'Supplier delivery','Phase 3 receipt test'
);
update phase3_inventory_fixture set movement_replay=biztrack.record_inventory_movement(
 business_id,product_id,'98000000-0000-4000-8000-000000000001',
 'received',5,'Supplier delivery','Phase 3 receipt test'
);
select throws_ok($test$select biztrack.record_inventory_movement(
 (select business_id from phase3_inventory_fixture),
 (select product_id from phase3_inventory_fixture),
 '98000000-0000-4000-8000-000000000009',
 'adjustment',-100,'Invalid adjustment','Must not create negative stock'
)$test$,
 'P0001','Inventory movement would create negative stock',
 'inventory adjustment cannot create negative stock');
select throws_ok($test$insert into biztrack.inventory_movements(
 business_id,product_id,created_by,movement_type,quantity,client_record_id
) values (
 (select business_id from phase3_inventory_fixture),
 (select product_id from phase3_inventory_fixture),
 auth.uid(),'adjustment',1,'98000000-0000-4000-8000-000000000002'
)$test$,
 '42501',null,'direct inventory ledger insert is denied');
update phase3_inventory_fixture set sale_id=(biztrack.post_product_sale(
 business_id,'98000000-0000-4000-8000-000000000003','2026-12-23T10:00:00Z'::timestamptz,
 jsonb_build_array(jsonb_build_object('product_id',product_id,'quantity',3)),
 'Sale to reverse'
)->>'sale_id')::uuid;
update phase3_inventory_fixture set pre_analytics=biztrack.product_sales_analytics(
 business_id,'2026-12-23'::date,'2026-12-23'::date
);
update phase3_inventory_fixture set reversal=biztrack.reverse_product_sale(
 business_id,sale_id,'98000000-0000-4000-8000-000000000004',
 'Customer cancellation'
);
update phase3_inventory_fixture set replay=biztrack.reverse_product_sale(
 business_id,sale_id,'98000000-0000-4000-8000-000000000004',
 'Customer cancellation'
);
update phase3_inventory_fixture set analytics=biztrack.product_sales_analytics(
 business_id,'2026-12-23'::date,'2026-12-23'::date
);
select is((select movement->>'movement_id' from phase3_inventory_fixture),
 (select movement_replay->>'movement_id' from phase3_inventory_fixture),
 'inventory movement retry returns the original movement without duplication');
select is((select (pre_analytics->>'revenue')::numeric from phase3_inventory_fixture),300::numeric,
 'analytics includes verified product revenue before reversal');
select is((select (pre_analytics->>'gross_profit')::numeric from phase3_inventory_fixture),120::numeric,
 'analytics derives gross profit from immutable sale-line cost snapshots');
select is((select stock_on_hand from biztrack.list_sales_products(
 (select business_id from phase3_inventory_fixture))
 where id=(select product_id from phase3_inventory_fixture)),15::numeric,
 'sale reversal restores sold stock exactly once');
select is((select status from biztrack.sales where id=(select sale_id from phase3_inventory_fixture)),
 'voided','reversal marks original sale voided without deleting it');
select is((select reversal->>'reversal_id' from phase3_inventory_fixture),
 (select replay->>'reversal_id' from phase3_inventory_fixture),
 'identical reversal retry returns the original reversal');
select is((select count(*) from biztrack.financial_adjustments
 where original_sale_id=(select sale_id from phase3_inventory_fixture)),1::bigint,
 'one financial adjustment is recorded for the reversal');
select is((select (analytics->>'revenue')::numeric from phase3_inventory_fixture),0::numeric,
 'reversed sale is excluded from verified revenue');
select is((select (analytics->>'gross_profit')::numeric from phase3_inventory_fixture),0::numeric,
 'reversed sale is excluded from verified gross profit');
select throws_ok($test$select biztrack.reverse_product_sale(
 (select business_id from phase3_inventory_fixture),
 (select sale_id from phase3_inventory_fixture),
 '98000000-0000-4000-8000-000000000005','Second reversal'
)$test$,
 'P0001','Posted product sale not found','a second reversal with a new mutation id is rejected');
reset role;

select * from finish();
rollback;
