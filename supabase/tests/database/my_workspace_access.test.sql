-- Signed-in members resolve their own role and effective permissions for the app.
begin;
select plan(9);

insert into auth.users(id,aud,role,email,encrypted_password,email_confirmed_at,raw_app_meta_data,raw_user_meta_data,created_at,updated_at)
values
 ('52000000-0000-4000-8000-000000000001','authenticated','authenticated','mwa-owner@biztrack.test','',now(),'{}','{}',now(),now()),
 ('52000000-0000-4000-8000-000000000002','authenticated','authenticated','mwa-sales@biztrack.test','',now(),'{}','{}',now(),now()),
 ('52000000-0000-4000-8000-000000000003','authenticated','authenticated','mwa-outsider@biztrack.test','',now(),'{}','{}',now(),now());

create temp table bt_mwa_fixture(business uuid, sales_role uuid, membership_id uuid);
grant select,insert,update on pg_temp.bt_mwa_fixture to authenticated;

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

select ok(has_function_privilege('authenticated','biztrack.my_workspace_access(uuid)','EXECUTE'),
  'authenticated members can resolve their own workspace access');
select ok(not has_function_privilege('anon','biztrack.my_workspace_access(uuid)','EXECUTE'),
  'anonymous visitors cannot resolve workspace access');

select pg_temp.act_as('52000000-0000-4000-8000-000000000001','mwa-owner@biztrack.test');
update bt_mwa_fixture set business=biztrack.create_business('Access Workspace',null,'KES','Africa/Nairobi');
update bt_mwa_fixture set sales_role=(select id from biztrack.roles
  where business_id=(select business from bt_mwa_fixture) and name='Salesperson');
select ok((select is_owner from biztrack.my_workspace_access((select business from bt_mwa_fixture))),
  'the workspace Owner is resolved as Owner');

select biztrack.create_invitation((select business from bt_mwa_fixture),'mwa-sales@biztrack.test',
  (select sales_role from bt_mwa_fixture),repeat('e',64),interval '7 days');
select pg_temp.act_as('52000000-0000-4000-8000-000000000002','mwa-sales@biztrack.test');
select biztrack.accept_invitation(repeat('e',64));
update bt_mwa_fixture set membership_id=(select id from biztrack.memberships
  where business_id=(select business from bt_mwa_fixture) and user_id='52000000-0000-4000-8000-000000000002');

select is((select membership_status from biztrack.my_workspace_access((select business from bt_mwa_fixture))),
  'active','an invited member resolves as active on the assigned role');
select is((select role_names from biztrack.my_workspace_access((select business from bt_mwa_fixture))),
  array['Salesperson']::text[],'the assigned role name is resolved for the signed-in member');
select ok((select 'sales.create'=any(permissions) and not ('reports.costs.read'=any(permissions))
  from biztrack.my_workspace_access((select business from bt_mwa_fixture))),
  'effective permissions follow the assigned role, not Owner authority');

select pg_temp.act_as('52000000-0000-4000-8000-000000000003','mwa-outsider@biztrack.test');
select is((select membership_status from biztrack.my_workspace_access((select business from bt_mwa_fixture))),
  'none','an unrelated signed-in account resolves no access');

select pg_temp.act_as_admin();
update biztrack.memberships set status='suspended' where id=(select membership_id from bt_mwa_fixture);
select pg_temp.act_as('52000000-0000-4000-8000-000000000002','mwa-sales@biztrack.test');
select is((select membership_status from biztrack.my_workspace_access((select business from bt_mwa_fixture))),
  'suspended','suspended members are reported as suspended');
select is((select coalesce(array_length(permissions,1),0) from biztrack.my_workspace_access((select business from bt_mwa_fixture))),
  0,'suspended members resolve no permissions');

select * from finish();
rollback;
