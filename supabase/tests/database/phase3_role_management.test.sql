-- BizTrack Phase 3: multi-role assignment, explicit overrides and owner-only role administration.
begin;
select plan(29);

insert into auth.users(id,aud,role,email,encrypted_password,email_confirmed_at,raw_app_meta_data,raw_user_meta_data,created_at,updated_at)
values
 ('11000000-0000-4000-8000-000000000001','authenticated','authenticated','role-owner@biztrack.test','',now(),'{}','{}',now(),now()),
 ('11000000-0000-4000-8000-000000000002','authenticated','authenticated','role-employee@biztrack.test','',now(),'{}','{}',now(),now());

create temp table bt_role_fixture(
 business_id uuid, membership_id uuid, sales_role uuid, inventory_role uuid, custom_role uuid,
 sale_occurred_at timestamptz, sale_result jsonb
);
grant select,insert,update on pg_temp.bt_role_fixture to authenticated;

select set_config('request.jwt.claim.sub','11000000-0000-4000-8000-000000000001',true);
select set_config('request.jwt.claims','{"sub":"11000000-0000-4000-8000-000000000001","role":"authenticated","email":"role-owner@biztrack.test"}',true);
set local role authenticated;
insert into bt_role_fixture(business_id) select biztrack.create_business('Role Management Test','KES');
update bt_role_fixture set
 sales_role=(select id from biztrack.roles where business_id=(select business_id from bt_role_fixture) and name='Salesperson');
update bt_role_fixture set inventory_role=biztrack.create_role(
 business_id,'Inventory Manager',
 array['inventory.manage','inventory.read','inventory.receive','inventory.adjust','products.read','products.create']);
update bt_role_fixture set custom_role=biztrack.create_role(business_id,'Customer Service',array['sales.create','reports.revenue.read','expenses.correct']);
select biztrack.set_role_permissions((select business_id from bt_role_fixture),(select custom_role from bt_role_fixture),array['reports.revenue.read','expenses.correct']);
update bt_role_fixture set membership_id=biztrack.create_invitation(
 business_id,'role-employee@biztrack.test',(select sales_role from bt_role_fixture),repeat('b',64),interval '7 days');
reset role;

select set_config('request.jwt.claim.sub','11000000-0000-4000-8000-000000000002',true);
select set_config('request.jwt.claims','{"sub":"11000000-0000-4000-8000-000000000002","role":"authenticated","email":"role-employee@biztrack.test"}',true);
set local role authenticated;
select biztrack.accept_invitation(repeat('b',64));
update bt_role_fixture set membership_id=(select id from biztrack.memberships where user_id=auth.uid());
reset role;

select set_config('request.jwt.claim.sub','11000000-0000-4000-8000-000000000001',true);
select set_config('request.jwt.claims','{"sub":"11000000-0000-4000-8000-000000000001","role":"authenticated","email":"role-owner@biztrack.test"}',true);
set local role authenticated;
select biztrack.assign_member_roles(
 (select business_id from bt_role_fixture),
 (select membership_id from bt_role_fixture),
 array[(select sales_role from bt_role_fixture),(select inventory_role from bt_role_fixture),(select custom_role from bt_role_fixture)]
);
select biztrack.set_member_permission((select business_id from bt_role_fixture),(select membership_id from bt_role_fixture),'inventory.manage',false);
select biztrack.set_member_permission((select business_id from bt_role_fixture),(select membership_id from bt_role_fixture),'reports.profit.read',true);
reset role;

select set_config('request.jwt.claim.sub','11000000-0000-4000-8000-000000000002',true);
select set_config('request.jwt.claims','{"sub":"11000000-0000-4000-8000-000000000002","role":"authenticated","email":"role-employee@biztrack.test"}',true);
set local role authenticated;
select is((select count(*) from biztrack.member_roles where membership_id=(select membership_id from bt_role_fixture)),3::bigint,'employee can hold multiple roles in one workspace');
select ok(biztrack_private.can((select business_id from bt_role_fixture),'sales.create'),'Salesperson role grants sales creation');
select ok(biztrack_private.can((select business_id from bt_role_fixture),'expenses.correct'),'expense correction is granted independently');
select ok(not biztrack_private.can((select business_id from bt_role_fixture),'sales.correct'),'expense correction does not grant sales correction');
select ok(biztrack_private.can((select business_id from bt_role_fixture),'products.create'),'Inventory Manager role grants product registration');
select ok(not biztrack_private.can((select business_id from bt_role_fixture),'inventory.manage'),'explicit employee denial overrides an assigned role grant');
select ok(biztrack_private.can((select business_id from bt_role_fixture),'reports.profit.read'),'explicit employee grant can add a permission');
select throws_ok($test$select biztrack.create_role((select business_id from bt_role_fixture),'Unauthorized',array[]::text[])$test$,
 'P0001','Owner permission required','employee cannot create workspace roles');
select throws_ok($test$select biztrack.assign_member_roles((select business_id from bt_role_fixture),(select membership_id from bt_role_fixture),array[(select sales_role from bt_role_fixture)])$test$,
 'P0001','Owner permission required','employee cannot assign roles');
select throws_ok($test$select biztrack.set_role_permissions((select business_id from bt_role_fixture),(select custom_role from bt_role_fixture),array[]::text[])$test$,
 'P0001','Owner permission required','employee cannot edit role permissions');
select throws_ok($test$select biztrack.clear_member_permission((select business_id from bt_role_fixture),(select membership_id from bt_role_fixture),'reports.profit.read')$test$,
 'P0001','Owner permission required','employee cannot clear their own permission overrides');
select throws_ok($test$select biztrack.archive_role((select business_id from bt_role_fixture),(select custom_role from bt_role_fixture))$test$,
 'P0001','Owner permission required','employee cannot archive workspace roles');
reset role;

-- Remove the broad inventory permission to prove the narrower RPC permissions work.
select set_config('request.jwt.claim.sub','11000000-0000-4000-8000-000000000001',true);
select set_config('request.jwt.claims','{"sub":"11000000-0000-4000-8000-000000000001","role":"authenticated","email":"role-owner@biztrack.test"}',true);
set local role authenticated;
select biztrack.set_role_permissions((select business_id from bt_role_fixture),(select inventory_role from bt_role_fixture),
 array['inventory.read','products.read','products.create','inventory.receive','inventory.adjust']);
select biztrack.clear_member_permission((select business_id from bt_role_fixture),(select membership_id from bt_role_fixture),'inventory.manage');
select biztrack.set_inventory_enabled((select business_id from bt_role_fixture),true);
reset role;

select set_config('request.jwt.claim.sub','11000000-0000-4000-8000-000000000002',true);
select set_config('request.jwt.claims','{"sub":"11000000-0000-4000-8000-000000000002","role":"authenticated","email":"role-employee@biztrack.test"}',true);
set local role authenticated;
select ok(not biztrack_private.can((select business_id from bt_role_fixture),'inventory.manage'),'removing the broad permission leaves inventory management disabled');
select is(biztrack.create_product((select business_id from bt_role_fixture),
 '21000000-0000-4000-8000-000000000001','22000000-0000-4000-8000-000000000001',
 'Vanilla Cup','VAN-01','cup',100,40,5),
 '22000000-0000-4000-8000-000000000001'::uuid,'products.create and inventory.receive authorize product registration without inventory.manage');
select biztrack.record_inventory_movement((select business_id from bt_role_fixture),
 '22000000-0000-4000-8000-000000000001','21000000-0000-4000-8000-000000000002',
 'adjustment',1,'Count correction','permission test');
select is((select count(*) from biztrack.inventory_movements where business_id=(select business_id from bt_role_fixture) and product_id='22000000-0000-4000-8000-000000000001'),2::bigint,'inventory.receive and inventory.adjust authorize stock ledger writes');
select is((select cost_price from biztrack.list_sales_products((select business_id from bt_role_fixture)) where id='22000000-0000-4000-8000-000000000001'),null::numeric,'product cost remains hidden without reports.costs.read');
update bt_role_fixture set sale_occurred_at=now();
update bt_role_fixture set sale_result=biztrack.post_product_sale(
 business_id,'21000000-0000-4000-8000-000000000003',sale_occurred_at,
 jsonb_build_array(jsonb_build_object('product_id','22000000-0000-4000-8000-000000000001','quantity',1))
);
select is(((select sale_result->>'gross_profit' from bt_role_fixture)::numeric),60::numeric,'explicit reports.profit.read grant exposes gross profit in a sale response');
reset role;

select set_config('request.jwt.claim.sub','11000000-0000-4000-8000-000000000001',true);
select set_config('request.jwt.claims','{"sub":"11000000-0000-4000-8000-000000000001","role":"authenticated","email":"role-owner@biztrack.test"}',true);
set local role authenticated;
select biztrack.clear_member_permission((select business_id from bt_role_fixture),(select membership_id from bt_role_fixture),'reports.profit.read');
reset role;

select set_config('request.jwt.claim.sub','11000000-0000-4000-8000-000000000002',true);
select set_config('request.jwt.claims','{"sub":"11000000-0000-4000-8000-000000000002","role":"authenticated","email":"role-employee@biztrack.test"}',true);
set local role authenticated;
select is((biztrack.post_product_sale((select business_id from bt_role_fixture),'21000000-0000-4000-8000-000000000003',
 (select sale_occurred_at from bt_role_fixture),
 jsonb_build_array(jsonb_build_object('product_id','22000000-0000-4000-8000-000000000001','quantity',1))
)->>'gross_profit'),null::text,'idempotent sale replay rechecks current profit permission');
reset role;

select set_config('request.jwt.claim.sub','11000000-0000-4000-8000-000000000001',true);
select set_config('request.jwt.claims','{"sub":"11000000-0000-4000-8000-000000000001","role":"authenticated","email":"role-owner@biztrack.test"}',true);
set local role authenticated;
select throws_ok($test$select biztrack.rename_role((select business_id from bt_role_fixture),(select sales_role from bt_role_fixture),'Boss')$test$,
 'P0001','Custom workspace role not found','standard role templates cannot be renamed');
select throws_ok($test$select biztrack.archive_role((select business_id from bt_role_fixture),(select custom_role from bt_role_fixture))$test$,
 'P0001','Reassign employees and invitations before archiving this role','assigned custom role cannot be archived');
select is((select count(*) from biztrack.audit_logs where business_id=(select business_id from bt_role_fixture) and action='member.roles_changed'),1::bigint,'role assignment is written to audit history');
select is((select count(*) from biztrack.audit_logs where business_id=(select business_id from bt_role_fixture) and action='role.permissions_changed'),2::bigint,'role permission changes are written to audit history');
select is((select count(*) from biztrack.roles where business_id=(select business_id from bt_role_fixture) and is_core),1::bigint,'workspace receives exactly one core Salesperson role');
select is((select count(*) from biztrack.roles where business_id=(select business_id from bt_role_fixture) and lower(name) in ('owner','developer')),0::bigint,'Owner and Developer are never workspace role rows');
select is((select count(*) from biztrack.role_permissions where role_id=(select custom_role from bt_role_fixture)),2::bigint,'role permission editor replaces the role permission set');
select is((select count(*) from biztrack.audit_logs where business_id=(select business_id from bt_role_fixture) and action='role.created'),2::bigint,'custom role creation is audited');
select is((select count(*) from biztrack.audit_logs where business_id=(select business_id from bt_role_fixture) and action='member.permission_changed'),2::bigint,'individual allow and deny overrides are audited');
select is((select count(*) from biztrack.audit_logs where business_id=(select business_id from bt_role_fixture) and action='member.permission_override_cleared'),2::bigint,'clearing an employee override is audited');
select biztrack.assign_member_roles(
 (select business_id from bt_role_fixture),
 (select membership_id from bt_role_fixture),
 array[(select sales_role from bt_role_fixture),(select inventory_role from bt_role_fixture)]
);
select biztrack.archive_role((select business_id from bt_role_fixture),(select custom_role from bt_role_fixture));
select ok((select is_archived from biztrack.roles where id=(select custom_role from bt_role_fixture)),'unassigned custom role can be archived');

select * from finish();
rollback;
