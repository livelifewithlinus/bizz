-- BizTrack Phase 3: owner-managed role templates and multiple roles per employee.
-- This migration is isolated to the BizTrack schema. Do not apply to the shared
-- Supabase project until the Phase 3 database/security gates and approval are complete.
begin;

alter table biztrack.roles
  add column if not exists is_archived boolean not null default false;
alter table biztrack.roles
  add column if not exists is_default boolean not null default false;

insert into biztrack.permissions(permission_key, description) values
 ('sales.reverse','Reverse posted sales'),
 ('expenses.correct','Correct or void expenses'),
 ('expenses.reverse','Reverse posted expenses'),
 ('products.read','View product catalogue'),
 ('products.create','Register products'),
 ('products.update','Edit product details'),
 ('products.archive','Archive products'),
 ('inventory.receive','Receive stock'),
 ('inventory.adjust','Adjust stock balances'),
 ('reports.revenue.read','View revenue totals'),
 ('reports.costs.read','View cost information'),
 ('reports.profit.read','View gross profit'),
 ('reports.expenses.read','View workspace expense reports'),
 ('members.invite','Invite employees'),
 ('members.suspend','Suspend or reactivate employees'),
 ('roles.manage','Create and manage workspace roles'),
 ('forms.manage','Create and manage forms'),
 ('forms.read_submissions','View form submissions')
on conflict(permission_key) do nothing;

create table biztrack.member_roles (
  business_id uuid not null,
  membership_id uuid not null,
  role_id uuid not null,
  assigned_by uuid not null references biztrack.profiles(id) on delete restrict,
  assigned_at timestamptz not null default now(),
  primary key (membership_id, role_id),
  foreign key (business_id, membership_id)
    references biztrack.memberships(business_id, id) on delete cascade,
  foreign key (business_id, role_id)
    references biztrack.roles(business_id, id) on delete restrict
);
create index member_roles_business_role_idx on biztrack.member_roles(business_id, role_id);
alter table biztrack.member_roles enable row level security;
grant select on biztrack.member_roles to authenticated;
create policy member_roles_read_owner_or_self on biztrack.member_roles
  for select to authenticated
  using (
    biztrack_private.is_owner(business_id)
    or exists (
      select 1 from biztrack.memberships m
      where m.id = membership_id and m.user_id = (select auth.uid())
        and m.status = 'active'
    )
  );

-- Backfill existing single-role memberships before changing permission evaluation.
insert into biztrack.member_roles(business_id, membership_id, role_id, assigned_by)
select m.business_id, m.id, m.role_id, b.owner_id
from biztrack.memberships m
join biztrack.businesses b on b.id = m.business_id
where not exists (
  select 1 from biztrack.member_roles mr
  where mr.membership_id = m.id and mr.role_id = m.role_id
)
on conflict do nothing;

create or replace function biztrack_private.sync_primary_membership_role()
returns trigger
language plpgsql
security definer
set search_path = pg_catalog, biztrack
as $$
declare v_owner uuid;
begin
  select owner_id into v_owner from biztrack.businesses where id = new.business_id;
  insert into biztrack.member_roles(business_id, membership_id, role_id, assigned_by)
  values(new.business_id, new.id, new.role_id, v_owner)
  on conflict (membership_id, role_id) do nothing;
  return new;
end
$$;

drop trigger if exists memberships_sync_primary_role on biztrack.memberships;
create trigger memberships_sync_primary_role
after insert or update of role_id on biztrack.memberships
for each row execute function biztrack_private.sync_primary_membership_role();

-- Role permissions are additive across assigned roles. A per-member explicit
-- denial/grant takes precedence over the combined role result.
create or replace function biztrack_private.can(p_business uuid, p_key text)
returns boolean
language sql
stable
security definer
set search_path = pg_catalog, biztrack, auth
as $$
  select biztrack_private.is_owner(p_business)
    or exists (
      select 1
      from biztrack.memberships m
      join biztrack.businesses b on b.id = m.business_id and b.status = 'active'
      join biztrack.permissions p on p.permission_key = p_key
      left join biztrack.member_permissions mp
        on mp.membership_id = m.id and mp.permission_id = p.id
      where m.business_id = p_business
        and m.user_id = (select auth.uid())
        and m.status = 'active'
        and coalesce(
          mp.granted,
          exists (
            select 1
            from biztrack.member_roles mr
            join biztrack.role_permissions rp
              on rp.role_id = mr.role_id and rp.permission_id = p.id
            join biztrack.roles r on r.id = mr.role_id
            where mr.membership_id = m.id
              and mr.business_id = p_business
              and not r.is_archived
          )
          or exists (
            select 1 from biztrack.role_permissions rp
            join biztrack.roles legacy_role on legacy_role.id = rp.role_id and not legacy_role.is_archived
            where rp.role_id = m.role_id and rp.permission_id = p.id
          )
        )
    )
$$;

-- Migrate the original Employee template to the standard Sales Attendant role.
update biztrack.roles
set name = 'Sales Attendant'
where not is_system and name = 'Employee';

-- Seed the remaining standard role templates for all existing workspaces.
insert into biztrack.roles(business_id, name)
select b.id, seed.role_name
from biztrack.businesses b
cross join (values
  ('Manager'),
  ('Supervisor'),
  ('Inventory Manager'),
  ('Accountant')
) as seed(role_name)
on conflict (business_id, (lower(name))) where (not is_system) do nothing;

-- Standard role defaults are starting points; the Owner can customize them.
with role_defaults(role_name, permission_key) as (
  values
    ('Sales Attendant','sales.create'),
    ('Sales Attendant','sales.read_own'),
    ('Sales Attendant','payments.create'),
    ('Sales Attendant','entries.create'),
    ('Sales Attendant','entries.read_own'),
    ('Sales Attendant','forms.submit'),
    ('Sales Attendant','inventory.read'),
    ('Supervisor','sales.create'),
    ('Supervisor','sales.read_own'),
    ('Supervisor','sales.read_all'),
    ('Supervisor','expenses.create'),
    ('Supervisor','expenses.read_own'),
    ('Supervisor','payments.create'),
    ('Supervisor','entries.create'),
    ('Supervisor','entries.read_own'),
    ('Supervisor','entries.read_all'),
    ('Supervisor','inventory.read'),
    ('Manager','sales.create'),
    ('Manager','sales.read_own'),
    ('Manager','sales.read_all'),
    ('Manager','sales.correct'),
    ('Manager','expenses.create'),
    ('Manager','expenses.read_own'),
    ('Manager','expenses.read_all'),
    ('Manager','payments.create'),
    ('Manager','inventory.read'),
    ('Manager','inventory.manage'),
    ('Manager','inventory.receive'),
    ('Manager','inventory.adjust'),
    ('Manager','products.read'),
    ('Manager','products.create'),
    ('Manager','products.update'),
    ('Manager','entries.create'),
    ('Manager','entries.read_own'),
    ('Manager','entries.read_all'),
    ('Manager','reports.read'),
    ('Manager','reports.revenue.read'),
    ('Inventory Manager','inventory.read'),
    ('Inventory Manager','inventory.manage'),
    ('Inventory Manager','inventory.receive'),
    ('Inventory Manager','inventory.adjust'),
    ('Inventory Manager','products.read'),
    ('Inventory Manager','products.create'),
    ('Inventory Manager','products.update'),
    ('Inventory Manager','products.archive'),
    ('Accountant','sales.read_all'),
    ('Accountant','expenses.read_all'),
    ('Accountant','reports.read'),
    ('Accountant','reports.revenue.read'),
    ('Accountant','reports.costs.read'),
    ('Accountant','reports.profit.read'),
    ('Accountant','reports.expenses.read')
)
insert into biztrack.role_permissions(role_id, permission_id)
select r.id, p.id
from biztrack.roles r
join role_defaults d on d.role_name = r.name
join biztrack.permissions p on p.permission_key = d.permission_key
where not r.is_system and not r.is_archived
on conflict do nothing;

-- Keep new workspaces consistent with the standard role catalogue.
create or replace function biztrack.seed_default_roles(p_business uuid)
returns void
language plpgsql
security definer
set search_path = pg_catalog, biztrack
as $$
declare v_sales uuid;
begin
  insert into biztrack.roles(business_id, name)
  values(p_business, 'Sales Attendant')
  on conflict (business_id, (lower(name))) where (not is_system)
  do update set is_archived = false
  returning id into v_sales;

  insert into biztrack.roles(business_id, name)
  values
    (p_business, 'Manager'),
    (p_business, 'Supervisor'),
    (p_business, 'Inventory Manager'),
    (p_business, 'Accountant')
  on conflict (business_id, (lower(name))) where (not is_system) do nothing;
  update biztrack.roles set is_default=true
  where business_id=p_business and not is_system
    and name in ('Sales Attendant','Manager','Supervisor','Inventory Manager','Accountant');

  with role_defaults(role_name, permission_key) as (
    values
      ('Sales Attendant','sales.create'),('Sales Attendant','sales.read_own'),
      ('Sales Attendant','payments.create'),('Sales Attendant','entries.create'),
      ('Sales Attendant','entries.read_own'),('Sales Attendant','forms.submit'),
      ('Sales Attendant','inventory.read'),
      ('Supervisor','sales.create'),('Supervisor','sales.read_own'),('Supervisor','sales.read_all'),
      ('Supervisor','expenses.create'),('Supervisor','expenses.read_own'),('Supervisor','payments.create'),
      ('Supervisor','entries.create'),('Supervisor','entries.read_own'),('Supervisor','entries.read_all'),
      ('Supervisor','inventory.read'),
      ('Manager','sales.create'),('Manager','sales.read_own'),('Manager','sales.read_all'),
      ('Manager','sales.correct'),('Manager','expenses.create'),('Manager','expenses.read_own'),
      ('Manager','expenses.read_all'),('Manager','payments.create'),('Manager','inventory.read'),
      ('Manager','inventory.manage'),('Manager','inventory.receive'),('Manager','inventory.adjust'),
      ('Manager','products.read'),('Manager','products.create'),('Manager','products.update'),
      ('Manager','entries.create'),('Manager','entries.read_own'),('Manager','entries.read_all'),
      ('Manager','reports.read'),('Manager','reports.revenue.read'),
      ('Inventory Manager','inventory.read'),('Inventory Manager','inventory.manage'),
      ('Inventory Manager','inventory.receive'),('Inventory Manager','inventory.adjust'),
      ('Inventory Manager','products.read'),('Inventory Manager','products.create'),
      ('Inventory Manager','products.update'),('Inventory Manager','products.archive'),
      ('Accountant','sales.read_all'),('Accountant','expenses.read_all'),('Accountant','reports.read'),
      ('Accountant','reports.revenue.read'),('Accountant','reports.costs.read'),
      ('Accountant','reports.profit.read'),('Accountant','reports.expenses.read')
  )
  insert into biztrack.role_permissions(role_id, permission_id)
  select r.id, p.id
  from biztrack.roles r
  join role_defaults d on d.role_name = r.name
  join biztrack.permissions p on p.permission_key = d.permission_key
  where r.business_id = p_business and not r.is_archived
  on conflict do nothing;
end
$$;

-- Replace workspace creation so every new workspace receives the six standard roles.
create or replace function biztrack.create_business(
  p_name text,
  p_business_type text default null,
  p_currency_code text default 'KES',
  p_timezone text default 'Africa/Nairobi'
)
returns uuid
language plpgsql
security definer
set search_path = pg_catalog, biztrack, auth
as $$
declare v_id uuid; v_user uuid := auth.uid();
begin
  if v_user is null then raise exception 'Authentication required'; end if;
  if length(trim(coalesce(p_name,''))) not between 1 and 120 then raise exception 'Invalid business name'; end if;
  insert into biztrack.profiles(id, full_name)
  values(v_user, nullif(auth.jwt()->'user_metadata'->>'full_name',''))
  on conflict(id) do nothing;
  insert into biztrack.businesses(owner_id,name,business_type,currency_code,timezone)
  values(v_user,trim(p_name),p_business_type,upper(p_currency_code),p_timezone)
  returning id into v_id;
  insert into biztrack.module_settings(business_id,module_key,enabled)
  values(v_id,'inventory',false);
  perform biztrack.seed_default_roles(v_id);
  insert into biztrack.audit_logs(business_id,actor_id,action,entity_type,entity_id)
  values(v_id,v_user,'business.created','business',v_id);
  return v_id;
end
$$;

create or replace function biztrack.create_role(
  p_business uuid,
  p_name text,
  p_permission_keys text[] default array[]::text[]
)
returns uuid
language plpgsql
security definer
set search_path = pg_catalog, biztrack, auth
as $$
declare v_role uuid; v_keys text[] := coalesce(p_permission_keys, array[]::text[]);
begin
  if not biztrack_private.is_owner(p_business) then raise exception 'Owner permission required'; end if;
  if length(trim(coalesce(p_name,''))) not between 2 and 60 then raise exception 'Role name must be 2 to 60 characters'; end if;
  if lower(trim(p_name)) in ('owner','developer') then raise exception 'This role name is reserved'; end if;
  if cardinality(v_keys) > 100 then raise exception 'Too many permissions'; end if;
  if exists (
    select 1 from unnest(v_keys) k
    left join biztrack.permissions p on p.permission_key = k
    where p.id is null
  ) then raise exception 'Unknown permission key'; end if;
  insert into biztrack.roles(business_id,name)
  values(p_business,trim(p_name)) returning id into v_role;
  insert into biztrack.role_permissions(role_id,permission_id)
  select v_role,p.id from biztrack.permissions p where p.permission_key = any(v_keys);
  insert into biztrack.audit_logs(business_id,actor_id,action,entity_type,entity_id,metadata)
  values(p_business,auth.uid(),'role.created','role',v_role,
    jsonb_build_object('name',trim(p_name),'permissions',to_jsonb(v_keys)));
  return v_role;
end
$$;

create or replace function biztrack.set_role_permissions(
  p_business uuid,
  p_role uuid,
  p_permission_keys text[]
)
returns void
language plpgsql
security definer
set search_path = pg_catalog, biztrack, auth
as $$
declare v_before text[]; v_after text[] := coalesce(p_permission_keys,array[]::text[]);
begin
  if not biztrack_private.is_owner(p_business) then raise exception 'Owner permission required'; end if;
  if cardinality(v_after) > 100 then raise exception 'Too many permissions'; end if;
  if not exists(select 1 from biztrack.roles where id=p_role and business_id=p_business and not is_archived) then
    raise exception 'Role not found or archived';
  end if;
  if exists (
    select 1 from unnest(v_after) k
    left join biztrack.permissions p on p.permission_key = k
    where p.id is null
  ) then raise exception 'Unknown permission key'; end if;
  select coalesce(array_agg(p.permission_key order by p.permission_key),array[]::text[])
  into v_before
  from biztrack.role_permissions rp join biztrack.permissions p on p.id=rp.permission_id
  where rp.role_id=p_role;
  delete from biztrack.role_permissions where role_id=p_role;
  insert into biztrack.role_permissions(role_id,permission_id)
  select p_role,p.id from biztrack.permissions p where p.permission_key=any(v_after);
  insert into biztrack.audit_logs(business_id,actor_id,action,entity_type,entity_id,metadata)
  values(p_business,auth.uid(),'role.permissions_changed','role',p_role,
    jsonb_build_object('before',to_jsonb(v_before),'after',to_jsonb(v_after)));
end
$$;

create or replace function biztrack.rename_role(p_business uuid,p_role uuid,p_name text)
returns void
language plpgsql
security definer
set search_path = pg_catalog, biztrack, auth
as $$
declare v_before text;
begin
  if not biztrack_private.is_owner(p_business) then raise exception 'Owner permission required'; end if;
  if length(trim(coalesce(p_name,''))) not between 2 and 60 then raise exception 'Role name must be 2 to 60 characters'; end if;
  if lower(trim(p_name)) in ('owner','developer') then raise exception 'This role name is reserved'; end if;
  select name into v_before from biztrack.roles
  where id=p_role and business_id=p_business and not is_system and not is_default and not is_archived
  for update;
  if not found then raise exception 'Custom workspace role not found'; end if;
  update biztrack.roles set name=trim(p_name) where id=p_role;
  insert into biztrack.audit_logs(business_id,actor_id,action,entity_type,entity_id,metadata)
  values(p_business,auth.uid(),'role.renamed','role',p_role,
    jsonb_build_object('before',v_before,'after',trim(p_name)));
end
$$;

create or replace function biztrack.archive_role(p_business uuid,p_role uuid)
returns void
language plpgsql
security definer
set search_path = pg_catalog, biztrack, auth
as $$
declare v_name text;
begin
  if not biztrack_private.is_owner(p_business) then raise exception 'Owner permission required'; end if;
  select name into v_name from biztrack.roles
  where id=p_role and business_id=p_business and not is_system and not is_default and not is_archived
  for update;
  if not found then raise exception 'Custom workspace role not found'; end if;
  if exists(select 1 from biztrack.memberships where business_id=p_business and role_id=p_role and status<>'removed')
     or exists(select 1 from biztrack.member_roles mr join biztrack.memberships m on m.id=mr.membership_id where mr.business_id=p_business and mr.role_id=p_role and m.status<>'removed')
     or exists(select 1 from biztrack.invitations where business_id=p_business and role_id=p_role and status='pending') then
    raise exception 'Reassign employees and invitations before archiving this role';
  end if;
  update biztrack.roles set is_archived=true where id=p_role;
  insert into biztrack.audit_logs(business_id,actor_id,action,entity_type,entity_id,metadata)
  values(p_business,auth.uid(),'role.archived','role',p_role,jsonb_build_object('name',v_name));
end
$$;

create or replace function biztrack.assign_member_roles(
  p_business uuid,
  p_membership uuid,
  p_role_ids uuid[]
)
returns void
language plpgsql
security definer
set search_path = pg_catalog, biztrack, auth
as $$
declare v_roles uuid[] := coalesce(p_role_ids,array[]::uuid[]); v_before uuid[];
begin
  if not biztrack_private.is_owner(p_business) then raise exception 'Owner permission required'; end if;
  if cardinality(v_roles) < 1 or cardinality(v_roles) > 20 then raise exception 'Assign between one and twenty roles'; end if;
  if cardinality(v_roles) <> (select count(distinct x) from unnest(v_roles) x) then raise exception 'Duplicate role assignment'; end if;
  if not exists(select 1 from biztrack.memberships where id=p_membership and business_id=p_business and status<>'removed' for update) then
    raise exception 'Active workspace membership not found';
  end if;
  if exists(
    select 1 from unnest(v_roles) x
    left join biztrack.roles r on r.id=x and r.business_id=p_business and not r.is_archived and not r.is_system
    where r.id is null
  ) then raise exception 'One or more roles do not belong to this workspace'; end if;
  select coalesce(array_agg(role_id order by role_id),array[]::uuid[]) into v_before
  from biztrack.member_roles where membership_id=p_membership;
  update biztrack.memberships set role_id=v_roles[1],updated_at=now()
  where id=p_membership and business_id=p_business;
  delete from biztrack.member_roles where membership_id=p_membership;
  insert into biztrack.member_roles(business_id,membership_id,role_id,assigned_by)
  select p_business,p_membership,x,auth.uid() from unnest(v_roles) x;
  insert into biztrack.audit_logs(business_id,actor_id,action,entity_type,entity_id,metadata)
  values(p_business,auth.uid(),'member.roles_changed','membership',p_membership,
    jsonb_build_object('before',to_jsonb(v_before),'after',to_jsonb(v_roles)));
end
$$;

revoke all on function biztrack.seed_default_roles(uuid),
  biztrack.create_role(uuid,text,text[]),
  biztrack.set_role_permissions(uuid,uuid,text[]),
  biztrack.rename_role(uuid,uuid,text),
  biztrack.archive_role(uuid,uuid),
  biztrack.assign_member_roles(uuid,uuid,uuid[])
from public, anon;
grant execute on function biztrack.create_role(uuid,text,text[]),
  biztrack.set_role_permissions(uuid,uuid,text[]),
  biztrack.rename_role(uuid,uuid,text),
  biztrack.archive_role(uuid,uuid),
  biztrack.assign_member_roles(uuid,uuid,uuid[])
to authenticated;


create or replace function biztrack.clear_member_permission(
  p_business uuid, p_membership uuid, p_permission text
)
returns void language plpgsql security definer
set search_path = pg_catalog, biztrack, auth
as $
declare v_permission uuid;
begin
  if not biztrack_private.is_owner(p_business) then raise exception 'Owner permission required'; end if;
  if not exists(select 1 from biztrack.memberships where id=p_membership and business_id=p_business and status<>'removed') then
    raise exception 'Membership not found';
  end if;
  select id into v_permission from biztrack.permissions where permission_key=p_permission;
  if v_permission is null then raise exception 'Unknown permission'; end if;
  delete from biztrack.member_permissions where membership_id=p_membership and permission_id=v_permission;
  insert into biztrack.audit_logs(business_id,actor_id,action,entity_type,entity_id,metadata)
  values(p_business,auth.uid(),'member.permission_override_cleared','membership',p_membership,
    jsonb_build_object('permission',p_permission,'override','inherit'));
end
$;
revoke all on function biztrack.clear_member_permission(uuid,uuid,text) from public,anon;
grant execute on function biztrack.clear_member_permission(uuid,uuid,text) to authenticated;

-- Keep archived roles out of normal Owner role lists while preserving audit references.
commit;
