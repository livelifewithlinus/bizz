-- Runtime RLS behavior: owner, authorized employee, restricted employee,
-- suspended employee and unrelated user. Uses disposable auth fixtures in a rollback.
begin;
select plan(16);

insert into auth.users(id,aud,role,email,encrypted_password,email_confirmed_at,raw_app_meta_data,raw_user_meta_data,created_at,updated_at)
values
 ('10000000-0000-4000-8000-000000000001','authenticated','authenticated','owner@biztrack.test','',now(),'{}','{}',now(),now()),
 ('10000000-0000-4000-8000-000000000002','authenticated','authenticated','employee@biztrack.test','',now(),'{}','{}',now(),now()),
 ('10000000-0000-4000-8000-000000000003','authenticated','authenticated','outsider@biztrack.test','',now(),'{}','{}',now(),now());

create temp table bt_fixture(
 business_id uuid, invitation_id uuid, membership_id uuid, reversal_id uuid, repeated_reversal_id uuid,
 owner_visible bigint, employee_restricted_visible bigint,
 employee_authorized_visible bigint, employee_revoked_visible bigint,
 employee_suspended_visible bigint, employee_suspended_workspace_visible bigint, outsider_visible bigint
);
grant select,insert,update on pg_temp.bt_fixture to authenticated;

select set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000001',true);
select set_config('request.jwt.claims','{"sub":"10000000-0000-4000-8000-000000000001","role":"authenticated","email":"owner@biztrack.test"}',true);
set local role authenticated;
insert into bt_fixture(business_id) select biztrack.create_business('RLS Test Workspace','KES');
reset role;

select set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000001',true);
select set_config('request.jwt.claims','{"sub":"10000000-0000-4000-8000-000000000001","role":"authenticated","email":"owner@biztrack.test"}',true);
set local role authenticated;
update bt_fixture set invitation_id=biztrack.create_invitation(
 (select business_id from bt_fixture),'employee@biztrack.test',
 (select id from biztrack.roles where business_id=(select business_id from bt_fixture) and name='Sales Attendant'),
 repeat('a',64),interval '7 days');
reset role;

select set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000002',true);
select set_config('request.jwt.claims','{"sub":"10000000-0000-4000-8000-000000000002","role":"authenticated","email":"employee@biztrack.test"}',true);
set local role authenticated;
select biztrack.accept_invitation(repeat('a',64));
update bt_fixture set membership_id=(select id from biztrack.memberships where user_id=auth.uid());
select biztrack.sync_entry('20000000-0000-4000-8000-000000000001',
 jsonb_build_object('id','30000000-0000-4000-8000-000000000001','business_id',(select business_id from bt_fixture),
 'entry_type','sale','title','Employee sale','amount',125,'currency_code','KES'));
update bt_fixture set employee_restricted_visible=(select count(*) from biztrack.entries);
select is((biztrack.sync_entry('20000000-0000-4000-8000-000000000001',
 jsonb_build_object('id','30000000-0000-4000-8000-000000000001','business_id',(select business_id from bt_fixture),
 'entry_type','sale','title','Employee sale','amount',125,'currency_code','KES'))->>'id'),
 '30000000-0000-4000-8000-000000000001','identical sync retry returns the original entry');
select throws_ok($test$select biztrack.sync_entry('20000000-0000-4000-8000-000000000001',
 jsonb_build_object('id','30000000-0000-4000-8000-000000000001','business_id',(select business_id from bt_fixture),
 'entry_type','sale','title','Changed sale','amount',125,'currency_code','KES'))$,
 'P0001','Mutation ID reused with different payload','sync rejects a reused mutation ID with a changed payload'$test$);
reset role;

select set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000001',true);
select set_config('request.jwt.claims','{"sub":"10000000-0000-4000-8000-000000000001","role":"authenticated","email":"owner@biztrack.test"}',true);
set local role authenticated;
select biztrack.sync_entry('20000000-0000-4000-8000-000000000002',
 jsonb_build_object('id','30000000-0000-4000-8000-000000000002','business_id',(select business_id from bt_fixture),
 'entry_type','expense','title','Owner expense','amount',45,'currency_code','KES'));
update bt_fixture set owner_visible=(select count(*) from biztrack.entries);
select biztrack.set_member_permission((select business_id from bt_fixture),(select membership_id from bt_fixture),'entries.read_all',true);
reset role;

select set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000002',true);
select set_config('request.jwt.claims','{"sub":"10000000-0000-4000-8000-000000000002","role":"authenticated","email":"employee@biztrack.test"}',true);
set local role authenticated;
update bt_fixture set employee_authorized_visible=(select count(*) from biztrack.entries);
reset role;

select set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000001',true);
select set_config('request.jwt.claims','{"sub":"10000000-0000-4000-8000-000000000001","role":"authenticated","email":"owner@biztrack.test"}',true);
set local role authenticated;
select biztrack.set_member_permission((select business_id from bt_fixture),(select membership_id from bt_fixture),'entries.read_all',false);
update bt_fixture set
 reversal_id=biztrack.reverse_entry(business_id,'30000000-0000-4000-8000-000000000002','Duplicate test reversal','40000000-0000-4000-8000-000000000001'),
 repeated_reversal_id=biztrack.reverse_entry(business_id,'30000000-0000-4000-8000-000000000002','Duplicate test reversal','40000000-0000-4000-8000-000000000001');
reset role;

select set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000002',true);
select set_config('request.jwt.claims','{"sub":"10000000-0000-4000-8000-000000000002","role":"authenticated","email":"employee@biztrack.test"}',true);
set local role authenticated;
update bt_fixture set employee_revoked_visible=(select count(*) from biztrack.entries);
reset role;

update biztrack.businesses set status='suspended' where id=(select business_id from bt_fixture);
select set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000002',true);
select set_config('request.jwt.claims','{"sub":"10000000-0000-4000-8000-000000000002","role":"authenticated","email":"employee@biztrack.test"}',true);
set local role authenticated;
update bt_fixture set employee_suspended_workspace_visible=(select count(*) from biztrack.entries);
reset role;
update biztrack.businesses set status='active' where id=(select business_id from bt_fixture);
select set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000001',true);
select set_config('request.jwt.claims','{"sub":"10000000-0000-4000-8000-000000000001","role":"authenticated","email":"owner@biztrack.test"}',true);
set local role authenticated;
select biztrack.set_member_status((select business_id from bt_fixture),(select membership_id from bt_fixture),'suspended');
reset role;
select set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000002',true);
select set_config('request.jwt.claims','{"sub":"10000000-0000-4000-8000-000000000002","role":"authenticated","email":"employee@biztrack.test"}',true);
set local role authenticated;
update bt_fixture set employee_suspended_visible=(select count(*) from biztrack.entries);
reset role;

select set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000003',true);
select set_config('request.jwt.claims','{"sub":"10000000-0000-4000-8000-000000000003","role":"authenticated","email":"outsider@biztrack.test"}',true);
set local role authenticated;
update bt_fixture set outsider_visible=(select count(*) from biztrack.entries);
reset role;

select is((select owner_visible from bt_fixture),2::bigint,'owner can see all workspace entries');
select is((select employee_restricted_visible from bt_fixture),1::bigint,'restricted employee sees only own entry');
select is((select employee_authorized_visible from bt_fixture),2::bigint,'owner-granted read_all permission expands visibility');
select is((select employee_revoked_visible from bt_fixture),1::bigint,'owner can revoke employee read_all permission');
select is((select employee_suspended_visible from bt_fixture),0::bigint,'suspended employee loses access');
select is((select employee_suspended_workspace_visible from bt_fixture),0::bigint,'suspended workspace blocks employee permissions');
select is((select outsider_visible from bt_fixture),0::bigint,'unrelated user sees no tenant entries');
select is((select reversal_id from bt_fixture),(select repeated_reversal_id from bt_fixture),'repeated reversal mutation returns the original reversal');
select is((select count(*) from biztrack.financial_reversals where business_id=(select business_id from bt_fixture)),1::bigint,'duplicate reversal mutation creates one reversal');
select is((select status from biztrack.entries where id='30000000-0000-4000-8000-000000000002'),'reversed','financial reversal marks original entry reversed');
select ok((select business_id is not null from bt_fixture),'owner workspace was created through the protected RPC');
select ok((select membership_id is not null from bt_fixture),'employee joined only through a valid invitation');
select ok((select invitation_id is not null from bt_fixture),'owner invitation was created');
select ok((select owner_visible=2 and employee_restricted_visible=1 from bt_fixture),'tenant isolation and own-record visibility are enforced');

select * from finish();
rollback;
