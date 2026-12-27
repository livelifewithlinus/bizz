-- BizTrack POS sale contract checks. Run after all BizTrack migrations.
-- Covers: catalogue fields, no stock validation or deduction, offline price
-- snapshots, idempotent replay, availability gating, tenant/permission checks,
-- RLS on direct tables, reversal behaviour and payment reporting.
begin;
select plan(48);

insert into auth.users(id,aud,role,email,encrypted_password,email_confirmed_at,raw_app_meta_data,raw_user_meta_data,created_at,updated_at)
values
 ('71000000-0000-4000-8000-000000000001','authenticated','authenticated','pos-owner-a@biztrack.test','',now(),'{}','{}',now(),now()),
 ('71000000-0000-4000-8000-000000000002','authenticated','authenticated','pos-sales-a@biztrack.test','',now(),'{}','{}',now(),now()),
 ('71000000-0000-4000-8000-000000000003','authenticated','authenticated','pos-suspended-a@biztrack.test','',now(),'{}','{}',now(),now()),
 ('71000000-0000-4000-8000-000000000004','authenticated','authenticated','pos-owner-b@biztrack.test','',now(),'{}','{}',now(),now()),
 ('71000000-0000-4000-8000-000000000005','authenticated','authenticated','pos-sales-b@biztrack.test','',now(),'{}','{}',now(),now());

create temp table bt_pos_fixture(
  business_a uuid, business_b uuid, sales_role_a uuid, sales_role_b uuid,
  product_zero uuid, product_stock uuid, product_unavailable uuid, product_archived uuid,
  product_other uuid, membership_sales uuid, membership_suspended uuid,
  occurred_at timestamptz, sale_id uuid, mutation_id uuid, replay_sale_id uuid, replay_mutation uuid,
  legacy_sale uuid, reverse_mutation uuid
);
grant select,insert,update on pg_temp.bt_pos_fixture to authenticated;
create temp table bt_pos_result(label text primary key, receipt jsonb);
grant select,insert,update on pg_temp.bt_pos_result to authenticated;

create function pg_temp.act_as(p_user uuid, p_email text) returns void language sql as $$
  select set_config('request.jwt.claim.sub', p_user::text, true),
         set_config('request.jwt.claims',
           json_build_object('sub', p_user, 'role', 'authenticated', 'email', p_email)::text, true),
         set_config('role', 'authenticated', true);
$$;
create function pg_temp.act_as_admin() returns void language sql as $$
  select set_config('role', 'none', true),
         set_config('request.jwt.claim.sub', '', true),
         set_config('request.jwt.claims', '{}', true);
$$;

insert into bt_pos_fixture default values;
update bt_pos_fixture
set product_zero = '72000001-0000-4000-8000-000000000001',
    product_stock = '72000002-0000-4000-8000-000000000002',
    product_unavailable = '72000003-0000-4000-8000-000000000003',
    product_archived = '72000004-0000-4000-8000-000000000004',
    product_other = '72000005-0000-4000-8000-000000000005',
    membership_sales = '73000001-0000-4000-8000-000000000001',
    membership_suspended = '73000002-0000-4000-8000-000000000002',
    occurred_at = now() - interval '1 hour',
    sale_id = '74000001-0000-4000-8000-000000000001',
    mutation_id = '75000001-0000-4000-8000-000000000001',
    replay_sale_id = '74000002-0000-4000-8000-000000000002',
    replay_mutation = '75000002-0000-4000-8000-000000000002',
    legacy_sale = '74000003-0000-4000-8000-000000000003',
    reverse_mutation = '75000003-0000-4000-8000-000000000003';

-- Owner A creates workspace, enables inventory and adds the catalogue.
select pg_temp.act_as('71000000-0000-4000-8000-000000000001','pos-owner-a@biztrack.test');
update bt_pos_fixture set business_a = biztrack.create_business('POS Contract A',null,'KES','Africa/Nairobi');
select biztrack.set_inventory_enabled((select business_a from bt_pos_fixture),true);
update bt_pos_fixture set sales_role_a = (
  select id from biztrack.roles where business_id=(select business_a from bt_pos_fixture) and name='Salesperson');

select biztrack.create_product(
  (select business_a from bt_pos_fixture),'76000001-0000-4000-8000-000000000001',
  (select product_zero from bt_pos_fixture),'Iced Latte','LATTE','cup',100,60,0);
select biztrack.create_product(
  (select business_a from bt_pos_fixture),'76000002-0000-4000-8000-000000000002',
  (select product_stock from bt_pos_fixture),'Chicken Sandwich','SAND','plate',250,100,5);
select biztrack.create_product(
  (select business_a from bt_pos_fixture),'76000003-0000-4000-8000-000000000003',
  (select product_unavailable from bt_pos_fixture),'Seasonal Cake','CAKE','slice',80,30,0);
select biztrack.create_product(
  (select business_a from bt_pos_fixture),'76000004-0000-4000-8000-000000000004',
  (select product_archived from bt_pos_fixture),'Old Menu Item','OLD','item',50,20,0);

select biztrack.pos_update_product_settings((select business_a from bt_pos_fixture),(select product_zero from bt_pos_fixture),'Drinks',true);
select biztrack.pos_update_product_settings((select business_a from bt_pos_fixture),(select product_stock from bt_pos_fixture),'Food',true);
select biztrack.pos_update_product_settings((select business_a from bt_pos_fixture),(select product_unavailable from bt_pos_fixture),'Bakery',false);
select biztrack.archive_product((select business_a from bt_pos_fixture),(select product_archived from bt_pos_fixture));

-- Owner B creates a separate workspace with its own product.
select pg_temp.act_as('71000000-0000-4000-8000-000000000004','pos-owner-b@biztrack.test');
update bt_pos_fixture set business_b = biztrack.create_business('POS Contract B',null,'KES','Africa/Nairobi');
select biztrack.set_inventory_enabled((select business_b from bt_pos_fixture),true);
update bt_pos_fixture set sales_role_b = (
  select id from biztrack.roles where business_id=(select business_b from bt_pos_fixture) and name='Salesperson');
select biztrack.create_product(
  (select business_b from bt_pos_fixture),'76000005-0000-4000-8000-000000000005',
  (select product_other from bt_pos_fixture),'Other Shop Tea','TEA','cup',70,20,0);

-- Staff fixtures for workspace A (active + suspended Salesperson) and workspace B.
select pg_temp.act_as_admin();
insert into biztrack.profiles(id,full_name) values
  ('71000000-0000-4000-8000-000000000002','POS Sales A'),
  ('71000000-0000-4000-8000-000000000003','POS Suspended A'),
  ('71000000-0000-4000-8000-000000000005','POS Sales B');
insert into biztrack.memberships(id,business_id,user_id,role_id,status) values
  ((select membership_sales from bt_pos_fixture),(select business_a from bt_pos_fixture),'71000000-0000-4000-8000-000000000002',(select sales_role_a from bt_pos_fixture),'active'),
  ((select membership_suspended from bt_pos_fixture),(select business_a from bt_pos_fixture),'71000000-0000-4000-8000-000000000003',(select sales_role_a from bt_pos_fixture),'suspended'),
  ('73000003-0000-4000-8000-000000000003',(select business_b from bt_pos_fixture),'71000000-0000-4000-8000-000000000005',(select sales_role_b from bt_pos_fixture),'active');
insert into biztrack.member_roles(business_id,membership_id,role_id,assigned_by) values
  ((select business_a from bt_pos_fixture),(select membership_sales from bt_pos_fixture),(select sales_role_a from bt_pos_fixture),'71000000-0000-4000-8000-000000000001'),
  ((select business_a from bt_pos_fixture),(select membership_suspended from bt_pos_fixture),(select sales_role_a from bt_pos_fixture),'71000000-0000-4000-8000-000000000001'),
  ((select business_b from bt_pos_fixture),'73000003-0000-4000-8000-000000000003',(select sales_role_b from bt_pos_fixture),'71000000-0000-4000-8000-000000000004')
on conflict do nothing;

-- 1. Schema and RPC contract.
select has_column('biztrack','products','category','products carry an Owner-managed category');
select has_column('biztrack','products','is_available','availability is a separate field from stock');
select has_column('biztrack','sales','inventory_tracked','sales record whether stock was tracked');
select has_column('biztrack','sale_payment_methods','payment_reference','sales keep an optional M-Pesa reference');
select has_function('biztrack','pos_list_products',array['uuid'],'POS catalogue RPC exists');
select has_function('biztrack','pos_post_sale',array['uuid','uuid','uuid','timestamp with time zone','jsonb','text','text'],'POS sale RPC exists');
select has_function('biztrack','pos_update_product_settings',array['uuid','uuid','text','boolean'],'Owner catalogue controls exist');

-- 2. Catalogue access as the Salesperson.
select pg_temp.act_as('71000000-0000-4000-8000-000000000002','pos-sales-a@biztrack.test');
select is((select count(*) from biztrack.pos_list_products((select business_a from bt_pos_fixture))),3::bigint,
  'Salesperson sees active catalogue products only');
select is((select stock_on_hand from biztrack.pos_list_products((select business_a from bt_pos_fixture))
  where id=(select product_zero from bt_pos_fixture)),0::numeric,
  'zero recorded stock is returned as information');
select is((select stock_on_hand from biztrack.pos_list_products((select business_a from bt_pos_fixture))
  where id=(select product_stock from bt_pos_fixture)),5::numeric,
  'recorded stock is returned for the Salesperson');
select is((select category from biztrack.pos_list_products((select business_a from bt_pos_fixture))
  where id=(select product_zero from bt_pos_fixture)),'Drinks'::text,
  'category is available for POS filtering');
select is((select is_available from biztrack.pos_list_products((select business_a from bt_pos_fixture))
  where id=(select product_unavailable from bt_pos_fixture)),false,
  'availability is exposed to the POS');
select is((select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace
  where n.nspname='biztrack' and p.proname='pos_list_products'
    and pg_get_function_result(p.oid) ilike '%cost_price%'),0::bigint,
  'the POS catalogue RPC never exposes cost prices');

-- 3. Recording a zero-stock M-Pesa sale.
insert into bt_pos_result(label,receipt)
select 'mpesa', biztrack.pos_post_sale(
  (select business_a from bt_pos_fixture),
  (select mutation_id from bt_pos_fixture),
  (select sale_id from bt_pos_fixture),
  (select occurred_at from bt_pos_fixture),
  jsonb_build_array(jsonb_build_object('product_id',(select product_zero from bt_pos_fixture),
    'name','Iced Latte','quantity',2,'unit_price',100)),
  'mpesa','SFE4K2XYZ9');

select pg_temp.act_as_admin();
select is(((select receipt from bt_pos_result where label='mpesa')->>'total')::numeric,200::numeric,
  'sale total is calculated from the captured lines');
select is((select receipt from bt_pos_result where label='mpesa')->>'payment_method','mpesa'::text,
  'M-Pesa is recorded as the payment method');
select is((select receipt from bt_pos_result where label='mpesa')->>'transaction_reference','74000001'::text,
  'a stable transaction reference is returned');
select is((select receipt from bt_pos_result where label='mpesa')->>'stock_tracked','false'::text,
  'POS sales report that stock is not tracked');
select ok((select inventory_tracked=false and created_by='71000000-0000-4000-8000-000000000002'
  and status='paid' and subtotal=200 from biztrack.sales where id=(select sale_id from bt_pos_fixture)),
  'sale is stored for the authenticated Salesperson with server-derived identity');
select is((select count(*) from biztrack.inventory_movements where product_id=(select product_zero from bt_pos_fixture)),0::bigint,
  'a zero-stock POS sale never deducts or creates stock movements');
select ok((select description='Iced Latte' and quantity=2 and unit_price=100 from biztrack.sale_items
  where sale_id=(select sale_id from bt_pos_fixture)),'product name and price snapshots are stored');
select is((select payment_reference from biztrack.sale_payment_methods
  where sale_id=(select sale_id from bt_pos_fixture)),'SFE4K2XYZ9'::text,
  'optional M-Pesa reference is stored with the payment');
select is((select count(*) from biztrack.sync_receipts where mutation_id=(select mutation_id from bt_pos_fixture)),1::bigint,
  'a sync receipt is written for idempotency');

-- 4. Offline price snapshot survives a later Owner price change.
select pg_temp.act_as('71000000-0000-4000-8000-000000000001','pos-owner-a@biztrack.test');
select biztrack.update_product(
  (select business_a from bt_pos_fixture),(select product_stock from bt_pos_fixture),
  'Chicken Sandwich','SAND','plate',300,100);
select pg_temp.act_as('71000000-0000-4000-8000-000000000002','pos-sales-a@biztrack.test');
insert into bt_pos_result(label,receipt)
select 'snapshot', biztrack.pos_post_sale(
  (select business_a from bt_pos_fixture),(select replay_mutation from bt_pos_fixture),
  (select replay_sale_id from bt_pos_fixture),now() - interval '2 hours',
  jsonb_build_array(jsonb_build_object('product_id',(select product_stock from bt_pos_fixture),
    'name','Chicken Sandwich','quantity',1,'unit_price',250)),
  'cash',null);
select pg_temp.act_as_admin();
select is(((select receipt from bt_pos_result where label='snapshot')->>'total')::numeric,250::numeric,
  'a sale synced after an Owner price change keeps the original sale price');
select is((select unit_price from biztrack.sale_items where sale_id=(select replay_sale_id from bt_pos_fixture)),250::numeric,
  'the sale line snapshot is not repriced');
select is((select selling_price from biztrack.products where id=(select product_stock from bt_pos_fixture)),300::numeric,
  'the Owner price change is preserved on the product');

-- 5. Selling beyond recorded stock is allowed and never deducts stock.
select pg_temp.act_as('71000000-0000-4000-8000-000000000002','pos-sales-a@biztrack.test');
select biztrack.pos_post_sale(
  (select business_a from bt_pos_fixture),'75000010-0000-4000-8000-000000000010',
  '74000010-0000-4000-8000-000000000010',now() - interval '30 minutes',
  jsonb_build_array(jsonb_build_object('product_id',(select product_stock from bt_pos_fixture),
    'name','Chicken Sandwich','quantity',100,'unit_price',300)),
  'cash',null);
select pg_temp.act_as_admin();
select is((select coalesce(sum(quantity),0) from biztrack.inventory_movements
  where product_id=(select product_stock from bt_pos_fixture)),5::numeric,
  'recorded stock is unchanged after selling more than stock on hand');

-- 6. Idempotent replay and conflicting mutation reuse.
select pg_temp.act_as('71000000-0000-4000-8000-000000000002','pos-sales-a@biztrack.test');
select is((biztrack.pos_post_sale(
  (select business_a from bt_pos_fixture),(select mutation_id from bt_pos_fixture),
  (select sale_id from bt_pos_fixture),(select occurred_at from bt_pos_fixture),
  jsonb_build_array(jsonb_build_object('product_id',(select product_zero from bt_pos_fixture),
    'name','Iced Latte','quantity',2,'unit_price',100)),
  'mpesa','SFE4K2XYZ9')->>'sale_id'),(select sale_id::text from bt_pos_fixture),
  'replaying the same mutation returns the original receipt');
select throws_ok(
  $test$select biztrack.pos_post_sale(
    (select business_a from bt_pos_fixture),(select mutation_id from bt_pos_fixture),
    (select sale_id from bt_pos_fixture),(select occurred_at from bt_pos_fixture),
    jsonb_build_array(jsonb_build_object('product_id',(select product_zero from bt_pos_fixture),
      'name','Iced Latte','quantity',3,'unit_price',100)),
    'mpesa','SFE4K2XYZ9')$test$,
  'P0001','Mutation ID reused with different payload',
  'reusing a mutation id with a different payload is rejected');
select pg_temp.act_as_admin();
select is((select count(*) from biztrack.sales where client_record_id=(select mutation_id from bt_pos_fixture)),1::bigint,
  'duplicate delivery creates exactly one sale');

-- 7. Availability is the only sale gate.
select pg_temp.act_as('71000000-0000-4000-8000-000000000002','pos-sales-a@biztrack.test');
select throws_ok(
  $test$select biztrack.pos_post_sale(
    (select business_a from bt_pos_fixture),'75000020-0000-4000-8000-000000000020',
    '74000020-0000-4000-8000-000000000020',now(),
    jsonb_build_array(jsonb_build_object('product_id',(select product_unavailable from bt_pos_fixture),
      'name','Seasonal Cake','quantity',1,'unit_price',80)),'cash',null)$test$,
  'P0001','Product "Seasonal Cake" is marked unavailable',
  'a product marked unavailable cannot be sold');
select throws_ok(
  $test$select biztrack.pos_post_sale(
    (select business_a from bt_pos_fixture),'75000021-0000-4000-8000-000000000021',
    '74000021-0000-4000-8000-000000000021',now(),
    jsonb_build_array(jsonb_build_object('product_id',(select product_archived from bt_pos_fixture),
      'name','Old Menu Item','quantity',1,'unit_price',50)),'cash',null)$test$,
  'P0001','Product "Old Menu Item" is no longer in the catalogue',
  'an archived product cannot be sold');
select throws_ok(
  $test$select biztrack.pos_post_sale(
    (select business_a from bt_pos_fixture),'75000022-0000-4000-8000-000000000022',
    '74000022-0000-4000-8000-000000000022',now(),
    jsonb_build_array(jsonb_build_object('product_id',(select product_other from bt_pos_fixture),
      'name','Other Shop Tea','quantity',1,'unit_price',70)),'cash',null)$test$,
  'P0001','A product in this sale does not belong to this workspace',
  'a product from another workspace is rejected');

-- 8. Authorization, suspension, tenancy and catalogue editing.
select throws_ok(
  $test$select biztrack.pos_update_product_settings(
    (select business_a from bt_pos_fixture),(select product_zero from bt_pos_fixture),'Drinks',false)$test$,
  'P0001','Product edit permission denied',
  'a Salesperson cannot change availability or category');
select pg_temp.act_as('71000000-0000-4000-8000-000000000003','pos-suspended-a@biztrack.test');
select throws_ok(
  $test$select biztrack.pos_post_sale(
    (select business_a from bt_pos_fixture),'75000023-0000-4000-8000-000000000023',
    '74000023-0000-4000-8000-000000000023',now(),
    jsonb_build_array(jsonb_build_object('product_id',(select product_zero from bt_pos_fixture),
      'name','Iced Latte','quantity',1,'unit_price',100)),'cash',null)$test$,
  'P0001','Workspace access denied','a suspended employee cannot record a POS sale');
select pg_temp.act_as('71000000-0000-4000-8000-000000000005','pos-sales-b@biztrack.test');
select throws_ok(
  $test$select biztrack.pos_post_sale(
    (select business_a from bt_pos_fixture),'75000024-0000-4000-8000-000000000024',
    '74000024-0000-4000-8000-000000000024',now(),
    jsonb_build_array(jsonb_build_object('product_id',(select product_unavailable from bt_pos_fixture),
      'name','Seasonal Cake','quantity',1,'unit_price',80)),'cash',null)$test$,
  'P0001','Workspace access denied','an employee of another workspace cannot record a sale');
select throws_ok(
  $test$select * from biztrack.pos_list_products((select business_a from bt_pos_fixture))$test$,
  'P0001','Workspace access denied','an employee of another workspace cannot read this catalogue');

-- 9. Owner catalogue control.
select pg_temp.act_as('71000000-0000-4000-8000-000000000001','pos-owner-a@biztrack.test');
select is((biztrack.pos_update_product_settings(
  (select business_a from bt_pos_fixture),(select product_unavailable from bt_pos_fixture),'Seasonal',true)->>'is_available'),
  'true'::text,'Owner can mark a product available again');
select pg_temp.act_as_admin();
select ok((select is_available and category='Seasonal' from biztrack.products
  where id=(select product_unavailable from bt_pos_fixture)),
  'Owner category and availability changes are stored');
select ok((select count(*) >= 2 from biztrack.audit_logs
  where action='product.availability_updated' and entity_id=(select product_unavailable from bt_pos_fixture)),
  'catalogue availability changes are audited');
select pg_temp.act_as('71000000-0000-4000-8000-000000000001','pos-owner-a@biztrack.test');

-- 10. Reversals: POS sales never create phantom stock; legacy sales still restore it.
select biztrack.reverse_product_sale(
  (select business_a from bt_pos_fixture),(select sale_id from bt_pos_fixture),
  (select reverse_mutation from bt_pos_fixture),'POS entry error');
select pg_temp.act_as_admin();
select ok((select status='voided' from biztrack.sales where id=(select sale_id from bt_pos_fixture)),
  'an Owner can reverse a POS sale');
select is((select count(*) from biztrack.inventory_movements where product_id=(select product_zero from bt_pos_fixture)),0::bigint,
  'reversing a POS sale does not create phantom stock');
select is((select coalesce(sum(quantity),0) from biztrack.inventory_movements
  where product_id=(select product_stock from bt_pos_fixture)),5::numeric,
  'reversing a POS sale leaves unrelated recorded stock untouched');
select pg_temp.act_as('71000000-0000-4000-8000-000000000001','pos-owner-a@biztrack.test');
update bt_pos_fixture set legacy_sale = (biztrack.post_product_sale_with_payment(
  (select business_a from bt_pos_fixture),'75000030-0000-4000-8000-000000000030',now(),
  jsonb_build_array(jsonb_build_object('product_id',(select product_stock from bt_pos_fixture),'quantity',1)),
  'cash','Legacy sale')->>'sale_id')::uuid;
select pg_temp.act_as_admin();
select is((select coalesce(sum(quantity),0) from biztrack.inventory_movements
  where product_id=(select product_stock from bt_pos_fixture)),4::numeric,
  'the legacy Inventory sale continues to deduct stock');
select pg_temp.act_as('71000000-0000-4000-8000-000000000001','pos-owner-a@biztrack.test');
select biztrack.reverse_product_sale(
  (select business_a from bt_pos_fixture),(select legacy_sale from bt_pos_fixture),
  '75000031-0000-4000-8000-000000000031','Legacy reversal');
select pg_temp.act_as_admin();
select is((select coalesce(sum(quantity),0) from biztrack.inventory_movements
  where product_id=(select product_stock from bt_pos_fixture)),5::numeric,
  'the legacy Inventory reversal still restores stock');

-- 11. RLS on direct tables and reporting integration.
select pg_temp.act_as('71000000-0000-4000-8000-000000000002','pos-sales-a@biztrack.test');
select is((select count(*) from biztrack.sales where created_by <> '71000000-0000-4000-8000-000000000002'),0::bigint,
  'a Salesperson only sees their own sales through RLS');
select throws_ok($test$select count(*) from biztrack.sale_payment_methods$test$,
  '42501','permission denied for table sale_payment_methods',
  'payment method records stay server-controlled');
insert into bt_pos_result(label,receipt)
select 'reporting', biztrack.pos_post_sale(
  (select business_a from bt_pos_fixture),'75000040-0000-4000-8000-000000000040',
  '74000040-0000-4000-8000-000000000040',now() - interval '5 minutes',
  jsonb_build_array(jsonb_build_object('product_id',(select product_stock from bt_pos_fixture),
    'name','Chicken Sandwich','quantity',1,'unit_price',300)),'mpesa','QK12AB34CD');
select pg_temp.act_as('71000000-0000-4000-8000-000000000001','pos-owner-a@biztrack.test');
select ok(((biztrack.product_sales_payment_analytics(
  (select business_a from bt_pos_fixture),(now()-interval '7 days')::date,now()::date)->>'mpesa_revenue')::numeric) > 0,
  'POS M-Pesa payments appear in Owner payment reporting');
select ok((biztrack.list_product_sales((select business_a from bt_pos_fixture),50)
  @> '[{"description":"POS sale"}]'::jsonb),
  'POS sales appear in the existing Owner sales history');

select * from finish();
rollback;
