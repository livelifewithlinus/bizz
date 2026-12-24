-- Phase 3: employee-side product/sales authorization and tenant isolation.
begin;
select plan(27);

select ok((select relrowsecurity from pg_class where oid='biztrack.products'::regclass),
  'product catalogue enforces RLS');
select ok((select relrowsecurity from pg_class where oid='biztrack.sales'::regclass),
  'sales enforce RLS');
select ok((select relrowsecurity from pg_class where oid='biztrack.inventory_movements'::regclass),
  'inventory movements enforce RLS');
select ok(not has_function_privilege('anon',
  'biztrack.list_sales_products(uuid)','EXECUTE'),
  'anonymous users cannot list workspace products');
select ok(not has_function_privilege('anon',
  'biztrack.post_product_sale(uuid,uuid,timestamptz,jsonb,text)','EXECUTE'),
  'anonymous users cannot post sales');
select ok(has_function_privilege('authenticated',
  'biztrack.post_product_sale(uuid,uuid,timestamptz,jsonb,text)','EXECUTE'),
  'authenticated users can invoke the guarded sale RPC');

insert into auth.users(id,aud,role,email,encrypted_password,email_confirmed_at,raw_app_meta_data,raw_user_meta_data,created_at,updated_at)
values
 ('91000000-0000-4000-8000-000000000001','authenticated','authenticated','phase3-owner@biztrack.test','',now(),'{}','{}',now(),now()),
 ('91000000-0000-4000-8000-000000000002','authenticated','authenticated','phase3-employee@biztrack.test','',now(),'{}','{}',now(),now()),
 ('91000000-0000-4000-8000-000000000003','authenticated','authenticated','phase3-outsider@biztrack.test','',now(),'{}','{}',now(),now());

create temp table phase3_employee_fixture(
 business_id uuid, product_id uuid, membership_id uuid, owner_sale_id uuid, sale_result jsonb,
 product_cost numeric, product_stock numeric, own_sales bigint, owner_sales bigint,
 employee_analytics jsonb, sales_history jsonb
);
grant select,insert,update on pg_temp.phase3_employee_fixture to authenticated;

-- Owner creates a workspace, enables inventory, registers a product and invites an employee.
select set_config('request.jwt.claim.sub','91000000-0000-4000-8000-000000000001',true);
select set_config('request.jwt.claims','{"sub":"91000000-0000-4000-8000-000000000001","role":"authenticated","email":"phase3-owner@biztrack.test"}',true);
set local role authenticated;
insert into phase3_employee_fixture(business_id)
select biztrack.create_business('Phase 3 Employee Test',null,'KES','Africa/Nairobi');
select biztrack.set_inventory_enabled((select business_id from phase3_employee_fixture),true);
update phase3_employee_fixture set product_id=biztrack.create_product(
 business_id,
 '92000000-0000-4000-8000-000000000001',
 '93000000-0000-4000-8000-000000000001',
 'Employee Test Product','P3-EMP-001','item',50,20,5
);
update phase3_employee_fixture set owner_sale_id=(
 biztrack.post_product_sale(
  business_id,
  '94000000-0000-4000-8000-000000000000',
  '2026-12-23T08:00:00Z'::timestamptz,
  jsonb_build_array(jsonb_build_object('product_id',product_id,'quantity',1)),
  'Owner report visibility sale'
 )->>'sale_id')::uuid;
select biztrack.create_invitation(
 (select business_id from phase3_employee_fixture),
 'phase3-employee@biztrack.test',
 (select id from biztrack.roles where business_id=(select business_id from phase3_employee_fixture) and name='Sales Attendant'),
 repeat('b',64),interval '7 days'
);
reset role;

-- Employee accepts the invitation. Owner then explicitly removes the default sales permission.
select set_config('request.jwt.claim.sub','91000000-0000-4000-8000-000000000002',true);
select set_config('request.jwt.claims','{"sub":"91000000-0000-4000-8000-000000000002","role":"authenticated","email":"phase3-employee@biztrack.test"}',true);
set local role authenticated;
select biztrack.accept_invitation(repeat('b',64));
update phase3_employee_fixture set membership_id=(
 select id from biztrack.memberships where user_id=auth.uid() and business_id=(select business_id from phase3_employee_fixture)
);
reset role;

select set_config('request.jwt.claim.sub','91000000-0000-4000-8000-000000000001',true);
select set_config('request.jwt.claims','{"sub":"91000000-0000-4000-8000-000000000001","role":"authenticated","email":"phase3-owner@biztrack.test"}',true);
set local role authenticated;
select biztrack.set_member_permission(
 (select business_id from phase3_employee_fixture),
 (select membership_id from phase3_employee_fixture),
 'sales.create',false
);
reset role;

select set_config('request.jwt.claim.sub','91000000-0000-4000-8000-000000000002',true);
select set_config('request.jwt.claims','{"sub":"91000000-0000-4000-8000-000000000002","role":"authenticated","email":"phase3-employee@biztrack.test"}',true);
set local role authenticated;
select throws_ok($test$select biztrack.post_product_sale(
 (select business_id from phase3_employee_fixture),
 '94000000-0000-4000-8000-000000000001',
 now(),
 jsonb_build_array(jsonb_build_object('product_id',(select product_id from phase3_employee_fixture),'quantity',1)),
 'Denied employee sale')$test$,
 'P0001','Sales creation permission denied',
 'employee without sales.create cannot post a sale');
select throws_ok($test$select biztrack.reverse_product_sale(
 (select business_id from phase3_employee_fixture),
 (select owner_sale_id from phase3_employee_fixture),
 '94000000-0000-4000-8000-000000000005',
 'Unauthorized employee reversal')$test$,
 'P0001','Sales correction permission denied',
 'employee without sales.correct cannot reverse an owner sale');
select throws_ok($test$select biztrack.record_inventory_movement(
 (select business_id from phase3_employee_fixture),
 (select product_id from phase3_employee_fixture),
 '94000000-0000-4000-8000-000000000006',
 'received',1,'Unauthorized receipt',null)$test$,
 'P0001','Stock receiving permission denied',
 'employee without inventory.receive cannot receive stock');
reset role;

-- Restore sales.create. Product cost remains hidden because employee lacks inventory.manage.
select set_config('request.jwt.claim.sub','91000000-0000-4000-8000-000000000001',true);
select set_config('request.jwt.claims','{"sub":"91000000-0000-4000-8000-000000000001","role":"authenticated","email":"phase3-owner@biztrack.test"}',true);
set local role authenticated;
select biztrack.set_member_permission(
 (select business_id from phase3_employee_fixture),
 (select membership_id from phase3_employee_fixture),
 'sales.create',true
);
reset role;

select set_config('request.jwt.claim.sub','91000000-0000-4000-8000-000000000002',true);
select set_config('request.jwt.claims','{"sub":"91000000-0000-4000-8000-000000000002","role":"authenticated","email":"phase3-employee@biztrack.test"}',true);
set local role authenticated;
update phase3_employee_fixture set
 product_cost=(select cost_price from biztrack.list_sales_products(business_id) where id=product_id),
 product_stock=(select stock_on_hand from biztrack.list_sales_products(business_id) where id=product_id);
update phase3_employee_fixture set sale_result=biztrack.post_product_sale(
 business_id,
 '94000000-0000-4000-8000-000000000002',
 '2026-12-23T10:00:00Z'::timestamptz,
 jsonb_build_array(jsonb_build_object('product_id',product_id,'quantity',2)),
 'Authorized employee sale'
);
update phase3_employee_fixture set own_sales=(select count(*) from biztrack.sales where business_id=phase3_employee_fixture.business_id);
update phase3_employee_fixture set employee_analytics=biztrack.product_sales_analytics(
 business_id,'2026-12-23'::date,'2026-12-23'::date
), sales_history=biztrack.list_product_sales(business_id,50);
reset role;

select is((select product_cost from phase3_employee_fixture),null::numeric,
  'employee without inventory.manage cannot read product cost');
select is((select product_stock from phase3_employee_fixture),4::numeric,
  'authorized employee can read the product catalogue and stock');
select is((select (sale_result->>'revenue')::numeric from phase3_employee_fixture),100::numeric,
  'employee sale revenue is derived from the catalogue');
select is((select (sale_result->>'gross_profit')::numeric from phase3_employee_fixture),null::numeric,
  'employee sale response does not disclose gross profit without inventory.manage');
select is((select (sale_result->>'created_by')::uuid from phase3_employee_fixture),
  '91000000-0000-4000-8000-000000000002'::uuid,
  'sale actor is the authenticated employee');
select is((select own_sales from phase3_employee_fixture),1::bigint,
  'employee can see their own posted sale');
select is((select (employee_analytics->>'revenue')::numeric from phase3_employee_fixture),100::numeric,
  'employee analytics includes their own verified sale');
select ok(
 (select employee_analytics->>'gross_profit' is null
   and sales_history->0->>'gross_profit' is null
   and sales_history->0->'lines'->0->>'unit_cost' is null
  from phase3_employee_fixture),
 'employee analytics and sales history hide derived and line-level cost data');

-- sales.read_all expands employee reports to the whole workspace; revoking it restores own-only visibility.
select set_config('request.jwt.claim.sub','91000000-0000-4000-8000-000000000001',true);
select set_config('request.jwt.claims','{"sub":"91000000-0000-4000-8000-000000000001","role":"authenticated","email":"phase3-owner@biztrack.test"}',true);
set local role authenticated;
select biztrack.set_member_permission(
 (select business_id from phase3_employee_fixture),
 (select membership_id from phase3_employee_fixture),
 'sales.read_all',true
);
reset role;
select set_config('request.jwt.claim.sub','91000000-0000-4000-8000-000000000002',true);
select set_config('request.jwt.claims','{"sub":"91000000-0000-4000-8000-000000000002","role":"authenticated","email":"phase3-employee@biztrack.test"}',true);
set local role authenticated;
update phase3_employee_fixture set employee_analytics=biztrack.product_sales_analytics(
 business_id,'2026-12-23'::date,'2026-12-23'::date
), sales_history=biztrack.list_product_sales(business_id,50);
reset role;
select is((select (employee_analytics->>'revenue')::numeric from phase3_employee_fixture),150::numeric,
  'employee with sales.read_all can report on all workspace sales');
select is((select jsonb_array_length(sales_history) from phase3_employee_fixture),2,
  'employee with sales.read_all can see all workspace sale records');

select set_config('request.jwt.claim.sub','91000000-0000-4000-8000-000000000001',true);
select set_config('request.jwt.claims','{"sub":"91000000-0000-4000-8000-000000000001","role":"authenticated","email":"phase3-owner@biztrack.test"}',true);
set local role authenticated;
select biztrack.set_member_permission(
 (select business_id from phase3_employee_fixture),
 (select membership_id from phase3_employee_fixture),
 'sales.read_all',false
);
reset role;
select set_config('request.jwt.claim.sub','91000000-0000-4000-8000-000000000002',true);
select set_config('request.jwt.claims','{"sub":"91000000-0000-4000-8000-000000000002","role":"authenticated","email":"phase3-employee@biztrack.test"}',true);
set local role authenticated;
update phase3_employee_fixture set employee_analytics=biztrack.product_sales_analytics(
 business_id,'2026-12-23'::date,'2026-12-23'::date
), sales_history=biztrack.list_product_sales(business_id,50);
-- Nairobi is UTC+3: this sale's UTC date is Dec 23 but its workspace date is Dec 24.
select biztrack.post_product_sale(
 (select business_id from phase3_employee_fixture),
 '94000000-0000-4000-8000-000000000004',
 '2026-12-23T22:30:00Z'::timestamptz,
 jsonb_build_array(jsonb_build_object('product_id',(select product_id from phase3_employee_fixture),'quantity',1)),
 'Nairobi timezone boundary sale'
);
update phase3_employee_fixture set employee_analytics=biztrack.product_sales_analytics(
 business_id,'2026-12-24'::date,'2026-12-24'::date
);
reset role;
select is((select (employee_analytics->>'revenue')::numeric from phase3_employee_fixture),50::numeric,
  'analytics assigns late UTC sale to the next Nairobi business date');

-- Suspension immediately blocks employee access to workspace RPCs and reports.
select set_config('request.jwt.claim.sub','91000000-0000-4000-8000-000000000001',true);
select set_config('request.jwt.claims','{"sub":"91000000-0000-4000-8000-000000000001","role":"authenticated","email":"phase3-owner@biztrack.test"}',true);
set local role authenticated;
select biztrack.set_member_status(
 (select business_id from phase3_employee_fixture),
 (select membership_id from phase3_employee_fixture),
 'suspended'
);
reset role;
select set_config('request.jwt.claim.sub','91000000-0000-4000-8000-000000000002',true);
select set_config('request.jwt.claims','{"sub":"91000000-0000-4000-8000-000000000002","role":"authenticated","email":"phase3-employee@biztrack.test"}',true);
set local role authenticated;
select throws_ok($test$select * from biztrack.list_sales_products(
 (select business_id from phase3_employee_fixture))$test$,
 'P0001','Workspace access denied',
 'suspended employee cannot read workspace products');
select throws_ok($test$select biztrack.product_sales_analytics(
 (select business_id from phase3_employee_fixture),'2026-12-23'::date,'2026-12-24'::date)$test$,
 'P0001','Workspace access denied',
 'suspended employee cannot access workspace reports');
reset role;

select set_config('request.jwt.claim.sub','91000000-0000-4000-8000-000000000001',true);
select set_config('request.jwt.claims','{"sub":"91000000-0000-4000-8000-000000000001","role":"authenticated","email":"phase3-owner@biztrack.test"}',true);
set local role authenticated;
update phase3_employee_fixture set owner_sales=(select count(*) from biztrack.sales where business_id=phase3_employee_fixture.business_id), sales_history=biztrack.list_product_sales(business_id,50);
reset role;
select is((select owner_sales from phase3_employee_fixture),3::bigint,
  'owner can see all three workspace sales including the Nairobi timezone-boundary sale');
select is((select jsonb_array_length(sales_history) from phase3_employee_fixture),3,
  'owner sales history includes every workspace sale');
select ok((select sales_history->0->>'gross_profit' is not null
  and sales_history->0->'lines'->0->>'unit_cost' is not null
  from phase3_employee_fixture),
  'owner sales history can access verified profit and cost details');

select set_config('request.jwt.claim.sub','91000000-0000-4000-8000-000000000003',true);
select set_config('request.jwt.claims','{"sub":"91000000-0000-4000-8000-000000000003","role":"authenticated","email":"phase3-outsider@biztrack.test"}',true);
set local role authenticated;
select throws_ok($test$select * from biztrack.list_sales_products(
 (select business_id from phase3_employee_fixture))$test$,
 'P0001','Workspace access denied',
 'unrelated user cannot list another workspace products');
select throws_ok($test$select biztrack.post_product_sale(
 (select business_id from phase3_employee_fixture),
 '94000000-0000-4000-8000-000000000003',
 now(),
 jsonb_build_array(jsonb_build_object('product_id',(select product_id from phase3_employee_fixture),'quantity',1)),
 'Outsider sale')$test$,
 'P0001','Workspace access denied',
 'unrelated user cannot post a sale into another workspace');
reset role;

select * from finish();
rollback;
