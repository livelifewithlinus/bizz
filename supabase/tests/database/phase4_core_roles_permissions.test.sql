-- Phase 4: core roles (Owner, Salesperson, Developer), granular permission
-- catalogue, owner-managed custom roles, per-employee overrides and scoped
-- developer access. Runs inside a transaction that is rolled back.
begin;
select plan(82);

insert into auth.users(id,aud,role,email,encrypted_password,email_confirmed_at,raw_app_meta_data,raw_user_meta_data,created_at,updated_at)
values
 ('51000000-0000-4000-8000-000000000001','authenticated','authenticated','p4-owner-a@biztrack.test','',now(),'{}','{}',now(),now()),
 ('51000000-0000-4000-8000-000000000002','authenticated','authenticated','p4-sales@biztrack.test','',now(),'{}','{}',now(),now()),
 ('51000000-0000-4000-8000-000000000003','authenticated','authenticated','p4-owner-b@biztrack.test','',now(),'{}','{}',now(),now()),
 ('51000000-0000-4000-8000-000000000004','authenticated','authenticated','p4-developer@biztrack.test','',now(),'{}','{}',now(),now()),
 ('51000000-0000-4000-8000-000000000005','authenticated','authenticated','p4-unverified@biztrack.test','',null,'{}','{}',now(),now()),
 ('51000000-0000-4000-8000-000000000006','authenticated','authenticated','p4-plain@biztrack.test','',now(),'{}','{}',now(),now());

create temp table bt_p4_fixture(
  business_a uuid, business_b uuid, sales_role uuid, cashier_role uuid,
  supervisor_role uuid, trainee_role uuid, membership_id uuid, product_id uuid,
  employee_entry_id uuid, staff_invite uuid, dev_grant uuid
);
grant select,insert,update on pg_temp.bt_p4_fixture to authenticated;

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

-- Two workspaces created by two different Owners plus the core role lookup.
select pg_temp.act_as('51000000-0000-4000-8000-000000000001','p4-owner-a@biztrack.test');
insert into bt_p4_fixture(business_a) select biztrack.create_business('Phase 4 Workspace A',null,'KES','Africa/Nairobi');
update bt_p4_fixture set sales_role=(
  select id from biztrack.roles where business_id=(select business_a from bt_p4_fixture) and name='Salesperson');
select pg_temp.act_as('51000000-0000-4000-8000-000000000003','p4-owner-b@biztrack.test');
update bt_p4_fixture set business_b=biztrack.create_business('Phase 4 Workspace B',null,'KES','Africa/Nairobi');

-- 1. Core role catalogue and permission separation.
select pg_temp.act_as('51000000-0000-4000-8000-000000000001','p4-owner-a@biztrack.test');
select is((select count(*) from biztrack.core_roles),3::bigint,'exactly three core roles are catalogued');
select ok((select not assignable from biztrack.core_roles where code='OWNER'),
  'Owner authority is never assignable as an ordinary role');
select ok((select scope='platform' from biztrack.core_roles where code='DEVELOPER'),
  'Developer is a platform-scoped role');
select ok((select count(distinct permission_key)=3 from biztrack.permissions
  where permission_key in ('reports.revenue.read','reports.costs.read','reports.profit.read')),
  'revenue, cost and profit remain separate permissions');
select is((select count(*) from biztrack.roles where is_system),0::bigint,
  'no global system workspace role rows remain');
select is((select array_agg(name order by name) from biztrack.roles
  where business_id=(select business_a from bt_p4_fixture)),
  array['Salesperson']::text[],'a new workspace starts with only the core Salesperson role');
select is((select array_agg(p.permission_key order by p.permission_key)
  from biztrack.role_permissions rp join biztrack.permissions p on p.id=rp.permission_id
  where rp.role_id=(select sales_role from bt_p4_fixture)),
  array['entries.create','entries.read_own','forms.submit','inventory.read',
        'payments.create','products.read','sales.create','sales.read_own']::text[],
  'Salesperson starts with the documented default permission set');
select ok((select is_core and is_default and not is_archived from biztrack.roles
  where id=(select sales_role from bt_p4_fixture)),
  'the core Salesperson role is the protected default role');
select ok(biztrack_private.is_owner((select business_a from bt_p4_fixture))
  and biztrack_private.can((select business_a from bt_p4_fixture),'reports.profit.read'),
  'Owner authority is derived from ownership and covers every permission');

-- 2. Reserved names and custom role administration.
select throws_ok($test$select biztrack.create_role((select business_a from bt_p4_fixture),'Owner',array[]::text[])$test$,
  'P0001','This role name is reserved','Owner cannot be recreated as a custom workspace role');
select throws_ok($test$select biztrack.create_role((select business_a from bt_p4_fixture),'Developer',array[]::text[])$test$,
  'P0001','This role name is reserved','Developer cannot be recreated as a workspace role');
select throws_ok($test$select biztrack.create_role((select business_a from bt_p4_fixture),'Salesperson',array[]::text[])$test$,
  'P0001','This role name is reserved','the core Salesperson role name is reserved');
update bt_p4_fixture set cashier_role=biztrack.create_role(business_a,'Cashier',array['sales.create','reports.revenue.read']);
select ok((select cashier_role is not null from bt_p4_fixture),'Owner can create a custom employee role');
update bt_p4_fixture set supervisor_role=biztrack.duplicate_role(business_a,cashier_role,'Supervisor');
select is((select array_agg(p.permission_key order by p.permission_key)
  from biztrack.role_permissions rp join biztrack.permissions p on p.id=rp.permission_id
  where rp.role_id=(select supervisor_role from bt_p4_fixture)),
  array['reports.revenue.read','sales.create']::text[],'duplicate_role copies the permission set');
select biztrack.rename_role((select business_a from bt_p4_fixture),(select supervisor_role from bt_p4_fixture),'Floor Supervisor');
select is((select name from biztrack.roles where id=(select supervisor_role from bt_p4_fixture)),
  'Floor Supervisor','Owner can rename a custom role');
update bt_p4_fixture set trainee_role=biztrack.create_role(business_a,'Trainee',array['sales.create']);
select biztrack.archive_role((select business_a from bt_p4_fixture),(select trainee_role from bt_p4_fixture));
select ok((select is_archived from biztrack.roles where id=(select trainee_role from bt_p4_fixture)),
  'Owner can archive an unassigned custom role');
select biztrack.set_role_permissions((select business_a from bt_p4_fixture),(select supervisor_role from bt_p4_fixture),
  array['sales.create','sales.read_all','reports.revenue.read','expenses.create']);
select is((select array_agg(p.permission_key order by p.permission_key)
  from biztrack.role_permissions rp join biztrack.permissions p on p.id=rp.permission_id
  where rp.role_id=(select supervisor_role from bt_p4_fixture)),
  array['expenses.create','reports.revenue.read','sales.create','sales.read_all']::text[],
  'role permission editor replaces the role permission set');

-- 3. Invite a Salesperson and verify defaults and restrictions.
select biztrack.create_invitation((select business_a from bt_p4_fixture),'p4-sales@biztrack.test',
  (select sales_role from bt_p4_fixture),repeat('c',64),interval '7 days');
select pg_temp.act_as('51000000-0000-4000-8000-000000000002','p4-sales@biztrack.test');
select biztrack.accept_invitation(repeat('c',64));
update bt_p4_fixture set membership_id=(select id from biztrack.memberships
  where user_id=auth.uid() and business_id=(select business_a from bt_p4_fixture));
select is((select status from biztrack.memberships where id=(select membership_id from bt_p4_fixture)),
  'active','invited Salesperson joins as an active member');
select ok(biztrack_private.can((select business_a from bt_p4_fixture),'sales.create')
  and biztrack_private.can((select business_a from bt_p4_fixture),'sales.read_own')
  and biztrack_private.can((select business_a from bt_p4_fixture),'entries.create')
  and biztrack_private.can((select business_a from bt_p4_fixture),'products.read')
  and biztrack_private.can((select business_a from bt_p4_fixture),'inventory.read')
  and biztrack_private.can((select business_a from bt_p4_fixture),'forms.submit'),
  'Salesperson can record sales, use Quick Entry and view permitted products');
select ok(not biztrack_private.can((select business_a from bt_p4_fixture),'reports.revenue.read')
  and not biztrack_private.can((select business_a from bt_p4_fixture),'reports.costs.read')
  and not biztrack_private.can((select business_a from bt_p4_fixture),'reports.profit.read'),
  'Salesperson cannot view revenue, product costs or profit by default');
select ok(not biztrack_private.can((select business_a from bt_p4_fixture),'staff.manage')
  and not biztrack_private.can((select business_a from bt_p4_fixture),'settings.manage')
  and not biztrack_private.can((select business_a from bt_p4_fixture),'sales.correct')
  and not biztrack_private.can((select business_a from bt_p4_fixture),'entries.read_all'),
  'Salesperson cannot manage staff, settings or other employees records');
select throws_ok($test$select biztrack.create_role((select business_a from bt_p4_fixture),'Rogue',array[]::text[])$test$,
  'P0001','Owner permission required','employee cannot create workspace roles');
select throws_ok($test$select biztrack.set_role_permissions((select business_a from bt_p4_fixture),(select supervisor_role from bt_p4_fixture),array[]::text[])$test$,
  'P0001','Owner permission required','employee cannot edit role permissions');
select throws_ok($test$select biztrack.assign_member_roles((select business_a from bt_p4_fixture),(select membership_id from bt_p4_fixture),array[(select supervisor_role from bt_p4_fixture)])$test$,
  'P0001','Owner permission required','employees cannot promote themselves');
select throws_ok($test$select biztrack.set_member_permission((select business_a from bt_p4_fixture),(select membership_id from bt_p4_fixture),'reports.profit.read',true)$test$,
  'P0001','Owner permission required','employees cannot grant themselves permissions');
select throws_ok($test$select biztrack.clear_member_permission((select business_a from bt_p4_fixture),(select membership_id from bt_p4_fixture),'sales.create')$test$,
  'P0001','Owner permission required','employees cannot alter their own overrides');
select throws_ok($test$select biztrack.set_inventory_enabled((select business_a from bt_p4_fixture),true)$test$,
  'P0001','Owner permission required','Salesperson cannot change workspace settings');
select throws_ok($test$select biztrack.list_workspace_team((select business_a from bt_p4_fixture))$test$,
  'P0001','Staff listing permission denied','Salesperson cannot list workspace staff');
select throws_ok($test$select biztrack.set_member_status((select business_a from bt_p4_fixture),(select membership_id from bt_p4_fixture),'suspended')$test$,
  'P0001','Owner permission required','Salesperson cannot change employee status');
select throws_ok($test$select biztrack.list_workspace_invitations((select business_a from bt_p4_fixture))$test$,
  'P0001','Staff invitation permission denied','Salesperson cannot view staff invitations');
select throws_ok($test$select biztrack.archive_role((select business_a from bt_p4_fixture),(select supervisor_role from bt_p4_fixture))$test$,
  'P0001','Owner permission required','Salesperson cannot archive roles');

-- 4. Owner-side guards for archived/core roles.
select pg_temp.act_as('51000000-0000-4000-8000-000000000001','p4-owner-a@biztrack.test');
select throws_ok($test$select biztrack.assign_member_roles((select business_a from bt_p4_fixture),(select membership_id from bt_p4_fixture),array[(select trainee_role from bt_p4_fixture)])$test$,
  'P0001','One or more roles do not belong to this workspace','archived roles cannot be assigned');
select throws_ok($test$select biztrack.create_invitation((select business_a from bt_p4_fixture),'p4-archived@biztrack.test',(select trainee_role from bt_p4_fixture),repeat('d',64),interval '7 days')$test$,
  'P0001','Role mismatch','archived roles cannot be invited to');
select throws_ok($test$select biztrack.rename_role((select business_a from bt_p4_fixture),(select sales_role from bt_p4_fixture),'Boss')$test$,
  'P0001','Custom workspace role not found','the core Salesperson role cannot be renamed');

-- 5. Product cost visibility for Owner versus Salesperson.
select biztrack.set_inventory_enabled((select business_a from bt_p4_fixture),true);
update bt_p4_fixture set product_id=biztrack.create_product(
  business_a,'51100000-0000-4000-8000-000000000001','51200000-0000-4000-8000-000000000001',
  'Cooking Sugar','SUG-1','kg',120,80,10);
select pg_temp.act_as('51000000-0000-4000-8000-000000000002','p4-sales@biztrack.test');
select is((select cost_price from biztrack.list_sales_products((select business_a from bt_p4_fixture))
  where id=(select product_id from bt_p4_fixture)),
  null::numeric,'Salesperson cannot see product cost prices');
select pg_temp.act_as('51000000-0000-4000-8000-000000000001','p4-owner-a@biztrack.test');
select is((select cost_price from biztrack.list_sales_products((select business_a from bt_p4_fixture))
  where id=(select product_id from bt_p4_fixture)),
  80::numeric,'Owner can see product cost prices');

-- 6. Combined roles, explicit denials and immediate enforcement.
select biztrack.assign_member_roles((select business_a from bt_p4_fixture),(select membership_id from bt_p4_fixture),
  array[(select sales_role from bt_p4_fixture),(select supervisor_role from bt_p4_fixture)]);
select pg_temp.act_as('51000000-0000-4000-8000-000000000002','p4-sales@biztrack.test');
select is((select count(*) from biztrack.member_roles where membership_id=(select membership_id from bt_p4_fixture)),
  2::bigint,'an employee can hold multiple roles in one workspace');
select ok(biztrack_private.can((select business_a from bt_p4_fixture),'expenses.create')
  and biztrack_private.can((select business_a from bt_p4_fixture),'sales.create')
  and biztrack_private.can((select business_a from bt_p4_fixture),'reports.revenue.read'),
  'multiple role grants combine additively');
select pg_temp.act_as('51000000-0000-4000-8000-000000000001','p4-owner-a@biztrack.test');
select biztrack.set_member_permission((select business_a from bt_p4_fixture),(select membership_id from bt_p4_fixture),'reports.revenue.read',false);
select pg_temp.act_as('51000000-0000-4000-8000-000000000002','p4-sales@biztrack.test');
select ok(not biztrack_private.can((select business_a from bt_p4_fixture),'reports.revenue.read'),
  'explicit employee denial overrides every role grant');
select pg_temp.act_as('51000000-0000-4000-8000-000000000001','p4-owner-a@biztrack.test');
select biztrack.clear_member_permission((select business_a from bt_p4_fixture),(select membership_id from bt_p4_fixture),'reports.revenue.read');
select pg_temp.act_as('51000000-0000-4000-8000-000000000002','p4-sales@biztrack.test');
select ok(biztrack_private.can((select business_a from bt_p4_fixture),'reports.revenue.read'),
  'clearing an override restores the role grant immediately');
select pg_temp.act_as('51000000-0000-4000-8000-000000000001','p4-owner-a@biztrack.test');
select biztrack.set_member_permission((select business_a from bt_p4_fixture),(select membership_id from bt_p4_fixture),'sales.create',false);
select pg_temp.act_as('51000000-0000-4000-8000-000000000002','p4-sales@biztrack.test');
select throws_ok($test$select biztrack.sync_entry('52000000-0000-4000-8000-000000000001',
  jsonb_build_object('id','52100000-0000-4000-8000-000000000001','business_id',(select business_a from bt_p4_fixture),
  'entry_type','sale','title','Denied sale','amount',50,'currency_code','KES'))$test$,
  'P0001','Sales creation permission denied','a permission denial blocks the next server write');
select pg_temp.act_as('51000000-0000-4000-8000-000000000001','p4-owner-a@biztrack.test');
select biztrack.clear_member_permission((select business_a from bt_p4_fixture),(select membership_id from bt_p4_fixture),'sales.create');
select biztrack.sync_entry('52000000-0000-4000-8000-000000000002',
  jsonb_build_object('id','52100000-0000-4000-8000-000000000002','business_id',(select business_a from bt_p4_fixture),
  'entry_type','expense','title','Owner expense','amount',30,'currency_code','KES'));
select pg_temp.act_as('51000000-0000-4000-8000-000000000002','p4-sales@biztrack.test');
update bt_p4_fixture set employee_entry_id=(biztrack.sync_entry('52000000-0000-4000-8000-000000000003',
  jsonb_build_object('id','52100000-0000-4000-8000-000000000003','business_id',(select business_a from bt_p4_fixture),
  'entry_type','sale','title','Employee sale','amount',75,'currency_code','KES'))->>'id')::uuid;
select ok((select employee_entry_id is not null from bt_p4_fixture),
  'restoring the permission allows the Salesperson sale to sync');
select is((select count(*) from biztrack.entries where business_id=(select business_a from bt_p4_fixture)),
  1::bigint,'Salesperson sees only their own quick entries');
select pg_temp.act_as('51000000-0000-4000-8000-000000000001','p4-owner-a@biztrack.test');
select is((select count(*) from biztrack.entries where business_id=(select business_a from bt_p4_fixture)),
  2::bigint,'Owner sees all workspace entries');

-- 7. Suspended employees lose access immediately and regain it on reactivation.
select biztrack.set_member_status((select business_a from bt_p4_fixture),(select membership_id from bt_p4_fixture),'suspended');
select pg_temp.act_as('51000000-0000-4000-8000-000000000002','p4-sales@biztrack.test');
select ok(not biztrack_private.can((select business_a from bt_p4_fixture),'sales.create'),
  'suspended employees lose role permissions immediately');
select is((select count(*) from biztrack.entries where business_id=(select business_a from bt_p4_fixture)),
  0::bigint,'suspended employees cannot read workspace data');
select throws_ok($test$select biztrack.sync_entry('52000000-0000-4000-8000-000000000004',
  jsonb_build_object('id','52100000-0000-4000-8000-000000000004','business_id',(select business_a from bt_p4_fixture),
  'entry_type','sale','title','Suspended sale','amount',20,'currency_code','KES'))$test$,
  'P0001','Workspace denied','suspended employees cannot write workspace data');
select pg_temp.act_as('51000000-0000-4000-8000-000000000001','p4-owner-a@biztrack.test');
select biztrack.set_member_status((select business_a from bt_p4_fixture),(select membership_id from bt_p4_fixture),'active');
select pg_temp.act_as('51000000-0000-4000-8000-000000000002','p4-sales@biztrack.test');
select ok(biztrack_private.can((select business_a from bt_p4_fixture),'sales.create'),
  'reactivating an employee restores access');

-- 8. Assigned roles are protected from archival until reassigned.
select pg_temp.act_as('51000000-0000-4000-8000-000000000001','p4-owner-a@biztrack.test');
select throws_ok($test$select biztrack.archive_role((select business_a from bt_p4_fixture),(select supervisor_role from bt_p4_fixture))$test$,
  'P0001','Reassign employees and invitations before archiving this role','an assigned custom role cannot be archived');
select biztrack.assign_member_roles((select business_a from bt_p4_fixture),(select membership_id from bt_p4_fixture),
  array[(select sales_role from bt_p4_fixture)]);
select biztrack.archive_role((select business_a from bt_p4_fixture),(select supervisor_role from bt_p4_fixture));
select ok((select is_archived from biztrack.roles where id=(select supervisor_role from bt_p4_fixture)),
  'an unassigned custom role can be archived');

-- 9. Delegated staff management cannot escalate beyond the inviter's access.
select biztrack.set_member_permission((select business_a from bt_p4_fixture),(select membership_id from bt_p4_fixture),'staff.invite',true);
select pg_temp.act_as('51000000-0000-4000-8000-000000000002','p4-sales@biztrack.test');
select throws_ok($test$select biztrack.create_invitation((select business_a from bt_p4_fixture),'p4-escalate@biztrack.test',(select cashier_role from bt_p4_fixture),repeat('d',64),interval '7 days')$test$,
  'P0001','Cannot invite an employee into a role with broader access than your own',
  'delegated staff cannot invite above their own access');
update bt_p4_fixture set staff_invite=biztrack.create_invitation(business_a,'p4-delegated@biztrack.test',
  (select sales_role from bt_p4_fixture),repeat('e',64),interval '7 days');
select ok((select staff_invite is not null from bt_p4_fixture),
  'delegated staff can invite into a role within their own access');
select is((select count(*) from biztrack.list_workspace_invitations((select business_a from bt_p4_fixture))
  where email='p4-delegated@biztrack.test'),1::bigint,'delegated staff can review pending invitations');
select biztrack.revoke_invitation((select staff_invite from bt_p4_fixture));
select pg_temp.act_as('51000000-0000-4000-8000-000000000001','p4-owner-a@biztrack.test');
select ok(exists(select 1 from biztrack.audit_logs
  where business_id=(select business_a from bt_p4_fixture)
    and action='invitation.revoked' and entity_id=(select staff_invite from bt_p4_fixture)),
  'delegated staff can revoke their pending invitation');

-- 10. Cross-workspace isolation.
select pg_temp.act_as('51000000-0000-4000-8000-000000000003','p4-owner-b@biztrack.test');
select throws_ok($test$select biztrack.create_role((select business_a from bt_p4_fixture),'Intruder',array[]::text[])$test$,
  'P0001','Owner permission required','another workspace Owner cannot create roles in workspace A');
select throws_ok($test$select biztrack.list_workspace_team((select business_a from bt_p4_fixture))$test$,
  'P0001','Staff listing permission denied','another workspace Owner cannot list workspace A staff');
select throws_ok($test$select biztrack.create_invitation((select business_a from bt_p4_fixture),'intruder@biztrack.test',(select sales_role from bt_p4_fixture),repeat('f',64),interval '7 days')$test$,
  'P0001','Staff invitation permission denied','another workspace Owner cannot invite into workspace A');
select throws_ok($test$select biztrack.grant_developer_access((select business_a from bt_p4_fixture),'51000000-0000-4000-8000-000000000004','diagnostics','Cross-tenant attempt',interval '1 hour')$test$,
  'P0001','Owner permission required','another workspace Owner cannot authorize developer access');
select is((select count(*) from biztrack.roles where business_id=(select business_a from bt_p4_fixture)),
  0::bigint,'cross-workspace role rows stay invisible');
select is((select count(*) from biztrack.core_roles),3::bigint,
  'the core role catalogue remains readable to authenticated users');

-- 11. Developer is a platform role with no automatic workspace access.
select pg_temp.act_as_admin();
select ok(not has_function_privilege('authenticated','biztrack.platform_assign_developer(uuid,text,text)','EXECUTE')
  and has_function_privilege('service_role','biztrack.platform_assign_developer(uuid,text,text)','EXECUTE'),
  'developer assignment is reserved for service-role platform administration');
select biztrack.platform_assign_developer('51000000-0000-4000-8000-000000000004','DEVELOPER',
  'Verified Supabase Auth identity p4-developer@biztrack.test');
select throws_ok($test$select biztrack.platform_assign_developer('51000000-0000-4000-8000-000000000005','DEVELOPER','Unverified account')$test$,
  'P0001','Supabase Auth identity is not verified','unverified identities cannot become Developer');
select throws_ok($test$select biztrack.platform_assign_developer('51000000-0000-4000-8000-000000000006','OWNER','Invalid platform role')$test$,
  'P0001','Unsupported platform role','only the DEVELOPER platform role can be assigned');
select pg_temp.act_as('51000000-0000-4000-8000-000000000004','p4-developer@biztrack.test');
select ok(biztrack_private.is_developer()
  and exists(select 1 from biztrack.my_platform_role() where role_code='DEVELOPER' and status='active'),
  'a verified platform assignment grants the Developer role');
select ok(not biztrack_private.is_owner((select business_a from bt_p4_fixture))
  and not biztrack_private.can((select business_a from bt_p4_fixture),'sales.create'),
  'Developer holds no workspace permissions automatically');
select is((select count(*) from biztrack.entries where business_id=(select business_a from bt_p4_fixture)),
  0::bigint,'Developer has no automatic access to sales or expense records');
select throws_ok($test$select biztrack.developer_workspace_diagnostics((select business_a from bt_p4_fixture))$test$,
  'P0001','Scoped developer access required','Developer diagnostics need a separate owner grant');
select throws_ok($test$select biztrack.list_workspace_team((select business_a from bt_p4_fixture))$test$,
  'P0001','Staff listing permission denied','Developer cannot use staff management');
select throws_ok($test$select biztrack.sync_entry('52000000-0000-4000-8000-000000000005',
  jsonb_build_object('id','52100000-0000-4000-8000-000000000005','business_id',(select business_a from bt_p4_fixture),
  'entry_type','sale','title','Developer sale','amount',20,'currency_code','KES'))$test$,
  'P0001','Workspace denied','Developer cannot write workspace records');
select pg_temp.act_as('51000000-0000-4000-8000-000000000006','p4-plain@biztrack.test');
select ok(not biztrack_private.is_developer() and not exists(select 1 from biztrack.my_platform_role()),
  'unassigned users hold no platform role');

-- 12. Owner-authorized, scoped, expiring and audited developer access.
select pg_temp.act_as('51000000-0000-4000-8000-000000000001','p4-owner-a@biztrack.test');
select throws_ok($test$select biztrack.grant_developer_access((select business_a from bt_p4_fixture),'51000000-0000-4000-8000-000000000004','full_access','Attempt',interval '1 hour')$test$,
  'P0001','Unsupported developer access scope','developer access only supports defined scopes');
select throws_ok($test$select biztrack.grant_developer_access((select business_a from bt_p4_fixture),'51000000-0000-4000-8000-000000000005','diagnostics','Attempt',interval '1 hour')$test$,
  'P0001','Developer identity is not verified','grants require a verified platform Developer');
select throws_ok($test$select biztrack.grant_developer_access((select business_a from bt_p4_fixture),'51000000-0000-4000-8000-000000000004','diagnostics','Attempt',interval '8 days')$test$,
  'P0001','Developer access must expire within 7 days','developer grants must be short-lived');
update bt_p4_fixture set dev_grant=biztrack.grant_developer_access(business_a,
  '51000000-0000-4000-8000-000000000004','diagnostics','Investigate sync latency',interval '1 hour');
select ok((select dev_grant is not null from bt_p4_fixture),
  'Owner can grant scoped developer diagnostics');
select pg_temp.act_as('51000000-0000-4000-8000-000000000004','p4-developer@biztrack.test');
select ok((select (d->>'business_id')=((select business_a from bt_p4_fixture))::text
    and not (d ? 'revenue') and not (d ? 'entries')
  from (select biztrack.developer_workspace_diagnostics((select business_a from bt_p4_fixture)) d) x),
  'developer diagnostics are limited to the authorized scope');
select throws_ok($test$select biztrack.list_developer_access((select business_a from bt_p4_fixture))$test$,
  'P0001','Owner permission required','Developer cannot manage developer grants');
select pg_temp.act_as('51000000-0000-4000-8000-000000000001','p4-owner-a@biztrack.test');
select is((select count(*) from biztrack.list_developer_access((select business_a from bt_p4_fixture))
  where grant_id=(select dev_grant from bt_p4_fixture)
    and developer_email='p4-developer@biztrack.test' and revoked_at is null),
  1::bigint,'Owner can review active developer grants');
select biztrack.revoke_developer_access((select business_a from bt_p4_fixture),(select dev_grant from bt_p4_fixture));
select throws_ok($test$select biztrack.revoke_developer_access((select business_a from bt_p4_fixture),(select dev_grant from bt_p4_fixture))$test$,
  'P0001','Active developer grant not found','revoked developer grants cannot be revoked twice');
select pg_temp.act_as('51000000-0000-4000-8000-000000000004','p4-developer@biztrack.test');
select throws_ok($test$select biztrack.developer_workspace_diagnostics((select business_a from bt_p4_fixture))$test$,
  'P0001','Scoped developer access required','revoked developer access is denied immediately');
select pg_temp.act_as_admin();
select biztrack.platform_revoke_developer('51000000-0000-4000-8000-000000000004','Engagement ended');
select pg_temp.act_as('51000000-0000-4000-8000-000000000004','p4-developer@biztrack.test');
select ok(not biztrack_private.is_developer(),'revoking the platform role removes Developer access');
select pg_temp.act_as('51000000-0000-4000-8000-000000000001','p4-owner-a@biztrack.test');
select is((select count(*) from biztrack.list_developer_access((select business_a from bt_p4_fixture))
  where developer_user_id='51000000-0000-4000-8000-000000000004' and revoked_at is null),
  0::bigint,'revoking the platform role closes outstanding grants');

-- 13. Every privileged role, staff and developer action is audited.
select is((select count(distinct action) from biztrack.audit_logs
  where business_id=(select business_a from bt_p4_fixture)
    and action in ('role.created','role.duplicated','role.renamed','role.archived','role.permissions_changed',
      'member.roles_changed','member.permission_changed','member.permission_override_cleared',
      'invitation.created','invitation.revoked','member.status_changed',
      'developer.access_granted','developer.access_revoked','developer.access_used')),
  14::bigint,'role, staff and developer access changes are audited');

select * from finish();
rollback;
