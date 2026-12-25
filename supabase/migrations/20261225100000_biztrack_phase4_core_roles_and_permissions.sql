-- BizTrack Phase 4: core roles (Owner, Salesperson, Developer), spec-aligned
-- permission catalogue, owner-managed custom roles and scoped developer access.
-- Isolated to the BizTrack schemas. Do not apply to the shared Supabase project
-- until local validation, backup review and explicit production approval are complete.
begin;

-- ---------------------------------------------------------------------------
-- 1. Permission catalogue: spec categories and missing granular permissions
-- ---------------------------------------------------------------------------
alter table biztrack.permissions
  add column if not exists category text not null default 'General';

insert into biztrack.permissions(permission_key, description, category) values
  ('sales.create','Record sales','Sales'),
  ('sales.read_own','View own sales history','Sales'),
  ('sales.read_all','View all sales','Sales'),
  ('sales.correct','Correct sales','Sales'),
  ('sales.reverse','Reverse sales','Sales'),
  ('products.read','View products and selling prices','Products'),
  ('products.create','Register products','Products'),
  ('products.edit','Edit products','Products'),
  ('products.archive','Archive products','Products'),
  ('inventory.read','View stock on hand','Inventory'),
  ('inventory.receive','Receive stock','Inventory'),
  ('inventory.adjust','Adjust stock','Inventory'),
  ('inventory.read_history','View stock movement history','Inventory'),
  ('expenses.create','Record expenses','Expenses'),
  ('expenses.read_own','View own expenses','Expenses'),
  ('expenses.read_all','View all expenses','Expenses'),
  ('expenses.correct','Correct expenses','Expenses'),
  ('expenses.delete','Delete or void expenses','Expenses'),
  ('reports.revenue.read','View revenue','Revenue'),
  ('reports.costs.read','View product costs','Costs'),
  ('reports.profit.read','View gross profit','Profit'),
  ('reports.read','Access dashboards and date-range reports','Reports'),
  ('staff.invite','Invite employees','Staff'),
  ('staff.suspend','Suspend and reactivate employees','Staff'),
  ('staff.manage','Manage employees','Staff'),
  ('settings.manage','Manage workspace configuration','Settings')
on conflict (permission_key) do update
  set description = excluded.description,
      category = excluded.category;

-- Legacy keys remain valid for backwards compatibility with existing custom roles.
update biztrack.permissions set category = 'Inventory' where permission_key = 'inventory.manage';
update biztrack.permissions set category = 'Sales' where permission_key = 'payments.create';
update biztrack.permissions set category = 'Staff' where permission_key = 'members.manage';
update biztrack.permissions set category = 'Quick Entry' where permission_key in ('entries.create','entries.read_own','entries.read_all','entries.correct');
update biztrack.permissions set category = 'Forms' where permission_key = 'forms.submit';
update biztrack.permissions set category = 'Other' where category = 'General';

-- ---------------------------------------------------------------------------
-- 2. Core role catalogue and role helpers
-- ---------------------------------------------------------------------------
create table if not exists biztrack.core_roles (
  code text primary key check (code in ('OWNER','SALESPERSON','DEVELOPER')),
  name text not null unique,
  scope text not null check (scope in ('workspace','platform')),
  assignable boolean not null,
  summary text not null
);
alter table biztrack.core_roles enable row level security;
revoke all on biztrack.core_roles from public, anon, authenticated;
grant select on biztrack.core_roles to authenticated;
drop policy if exists core_roles_read on biztrack.core_roles;
create policy core_roles_read on biztrack.core_roles for select to authenticated using (true);

insert into biztrack.core_roles(code, name, scope, assignable, summary) values
  ('OWNER','Owner','workspace',false,'Highest workspace authority. Derived from business ownership and never assignable.'),
  ('SALESPERSON','Salesperson','workspace',true,'Default employee role for recording sales, personal sales history and Quick Entry.'),
  ('DEVELOPER','Developer','platform',true,'Platform-level technical role. Grants no workspace data without a separate owner-authorized, scoped and audited grant.')
on conflict (code) do update
  set name = excluded.name, scope = excluded.scope, assignable = excluded.assignable, summary = excluded.summary;

create or replace function biztrack_private.role_name_reserved(p_name text)
returns boolean
language sql immutable
set search_path = pg_catalog
as $$ select lower(trim(coalesce(p_name,''))) in ('owner','salesperson','developer') $$;

-- Default Salesperson permissions. Offline submission and sync are client
-- capabilities that operate inside these server-enforced permissions.
create or replace function biztrack_private.salesperson_default_permissions()
returns text[]
language sql immutable
set search_path = pg_catalog
as $$ select array[
  'sales.create','sales.read_own','products.read','inventory.read',
  'entries.create','entries.read_own','forms.submit','payments.create'
]::text[] $$;

-- Effective permissions for one active membership: role grants (additive)
-- adjusted by an explicit per-member allow/deny override. Owner authority is
-- separate and never produced by this helper.
create or replace function biztrack_private.member_permission_keys(p_business uuid, p_membership uuid)
returns text[]
language sql stable security definer
set search_path = pg_catalog, biztrack, auth
as $$
  select coalesce(array_agg(p.permission_key order by p.permission_key), array[]::text[])
  from biztrack.memberships m
  join biztrack.businesses b on b.id = m.business_id and b.status = 'active'
  join biztrack.permissions p on true
  left join biztrack.member_permissions mp
    on mp.membership_id = m.id and mp.permission_id = p.id
  where m.id = p_membership
    and m.business_id = p_business
    and m.status = 'active'
    and coalesce(
      mp.granted,
      exists (
        select 1
        from biztrack.member_roles mr
        join biztrack.role_permissions rp
          on rp.role_id = mr.role_id and rp.permission_id = p.id
        join biztrack.roles r
          on r.id = mr.role_id and not r.is_archived and r.business_id = p_business
        where mr.membership_id = m.id and mr.business_id = p_business
      )
      or exists (
        select 1
        from biztrack.role_permissions rp
        join biztrack.roles legacy_role
          on legacy_role.id = rp.role_id and not legacy_role.is_archived
        where rp.role_id = m.role_id and rp.permission_id = p.id
      )
    )
$$;

create or replace function biztrack_private.role_permission_keys(p_role uuid)
returns text[]
language sql stable security definer
set search_path = pg_catalog, biztrack
as $$
  select coalesce(array_agg(p.permission_key order by p.permission_key), array[]::text[])
  from biztrack.role_permissions rp
  join biztrack.permissions p on p.id = rp.permission_id
  where rp.role_id = p_role
$$;

-- ---------------------------------------------------------------------------
-- 3. Roles: exactly one core Salesperson per workspace
-- ---------------------------------------------------------------------------
alter table biztrack.roles
  add column if not exists is_core boolean not null default false;

-- The old global 'Employee' template is retired; workspace roles are explicit.
delete from biztrack.roles where is_system and lower(name) in ('employee','salesperson','developer','owner');

update biztrack.roles
set name = 'Salesperson', is_core = true, is_default = true
where not is_system and name = 'Sales Attendant'
  and not exists (
    select 1 from biztrack.roles other
    where other.business_id = biztrack.roles.business_id
      and not other.is_system and lower(other.name) = 'salesperson'
      and other.id <> biztrack.roles.id
  );

update biztrack.roles
set is_core = true, is_default = true, is_archived = false
where not is_system and lower(name) = 'salesperson';

-- Every existing workspace receives the core Salesperson role.
insert into biztrack.roles(business_id, name, is_core, is_default)
select b.id, 'Salesperson', true, true
from biztrack.businesses b
where not exists (
  select 1 from biztrack.roles r
  where r.business_id = b.id and not r.is_system and r.is_core
);

-- Former standard templates stay available as ordinary custom roles that the
-- Owner can rename, duplicate or archive.
update biztrack.roles
set is_default = false
where not is_system and not is_core and is_default;

create unique index if not exists roles_business_core_uq
  on biztrack.roles(business_id) where is_core;

-- Normalize the core Salesperson role to its documented default permission set.
delete from biztrack.role_permissions rp
using biztrack.roles r
where rp.role_id = r.id
  and r.is_core
  and rp.permission_id in (
    select id from biztrack.permissions
    where permission_key <> all (biztrack_private.salesperson_default_permissions())
  );

insert into biztrack.role_permissions(role_id, permission_id)
select r.id, p.id
from biztrack.roles r
join biztrack.permissions p on p.permission_key = any(biztrack_private.salesperson_default_permissions())
where r.is_core
on conflict do nothing;

-- New workspaces receive only the core Salesperson role. Extra employee roles
-- are created deliberately by the Owner.
create or replace function biztrack.seed_default_roles(p_business uuid)
returns void
language plpgsql security definer
set search_path = pg_catalog, biztrack, biztrack_private
as $$
declare v_core uuid;
begin
  insert into biztrack.roles(business_id, name, is_core, is_default)
  values (p_business, 'Salesperson', true, true)
  on conflict (business_id, (lower(name))) where (not is_system)
  do update set is_archived = false, is_core = true, is_default = true
  returning id into v_core;

  if v_core is null then
    select id into v_core from biztrack.roles where business_id = p_business and is_core;
  end if;

  insert into biztrack.role_permissions(role_id, permission_id)
  select v_core, p.id
  from biztrack.permissions p
  where p.permission_key = any(biztrack_private.salesperson_default_permissions())
  on conflict do nothing;
end
$$;

-- ---------------------------------------------------------------------------
-- 4. Role administration edits (Owner only)
-- ---------------------------------------------------------------------------
create or replace function biztrack.create_role(
  p_business uuid,
  p_name text,
  p_permission_keys text[] default array[]::text[]
) returns uuid
language plpgsql security definer
set search_path = pg_catalog, biztrack, auth
as $$
declare v_role uuid; v_keys text[] := coalesce(p_permission_keys, array[]::text[]);
begin
  if not biztrack_private.is_owner(p_business) then raise exception 'Owner permission required'; end if;
  if length(trim(coalesce(p_name,''))) not between 2 and 60 then raise exception 'Role name must be 2 to 60 characters'; end if;
  if biztrack_private.role_name_reserved(p_name) then raise exception 'This role name is reserved'; end if;
  if exists (
    select 1 from biztrack.roles
    where business_id = p_business and not is_system and lower(name) = lower(trim(p_name))
  ) then raise exception 'A role with this name already exists'; end if;
  if cardinality(v_keys) > 100 then raise exception 'Too many permissions'; end if;
  if exists (
    select 1 from unnest(v_keys) k
    left join biztrack.permissions p on p.permission_key = k
    where p.id is null
  ) then raise exception 'Unknown permission key'; end if;
  insert into biztrack.roles(business_id, name, is_core, is_default)
  values (p_business, trim(p_name), false, false)
  returning id into v_role;
  insert into biztrack.role_permissions(role_id, permission_id)
  select v_role, p.id from biztrack.permissions p where p.permission_key = any(v_keys);
  insert into biztrack.audit_logs(business_id, actor_id, action, entity_type, entity_id, metadata)
  values (p_business, auth.uid(), 'role.created', 'role', v_role,
    jsonb_build_object('name', trim(p_name), 'permissions', to_jsonb(v_keys)));
  return v_role;
end
$$;

create or replace function biztrack.duplicate_role(p_business uuid, p_role uuid, p_name text)
returns uuid
language plpgsql security definer
set search_path = pg_catalog, biztrack, auth
as $$
declare v_new uuid; v_source_name text;
begin
  if not biztrack_private.is_owner(p_business) then raise exception 'Owner permission required'; end if;
  if length(trim(coalesce(p_name,''))) not between 2 and 60 then raise exception 'Role name must be 2 to 60 characters'; end if;
  if biztrack_private.role_name_reserved(p_name) then raise exception 'This role name is reserved'; end if;
  select name into v_source_name from biztrack.roles
  where id = p_role and business_id = p_business and not is_system and not is_archived
  for update;
  if not found then raise exception 'Workspace role not found'; end if;
  if exists (
    select 1 from biztrack.roles
    where business_id = p_business and not is_system and lower(name) = lower(trim(p_name))
  ) then raise exception 'A role with this name already exists'; end if;
  insert into biztrack.roles(business_id, name, is_core, is_default)
  values (p_business, trim(p_name), false, false)
  returning id into v_new;
  insert into biztrack.role_permissions(role_id, permission_id)
  select v_new, permission_id from biztrack.role_permissions where role_id = p_role;
  insert into biztrack.audit_logs(business_id, actor_id, action, entity_type, entity_id, metadata)
  values (p_business, auth.uid(), 'role.duplicated', 'role', v_new,
    jsonb_build_object('name', trim(p_name), 'source_role_id', p_role, 'source_name', v_source_name));
  return v_new;
end
$$;

create or replace function biztrack.rename_role(p_business uuid, p_role uuid, p_name text)
returns void
language plpgsql security definer
set search_path = pg_catalog, biztrack, auth
as $$
declare v_before text;
begin
  if not biztrack_private.is_owner(p_business) then raise exception 'Owner permission required'; end if;
  if length(trim(coalesce(p_name,''))) not between 2 and 60 then raise exception 'Role name must be 2 to 60 characters'; end if;
  if biztrack_private.role_name_reserved(p_name) then raise exception 'This role name is reserved'; end if;
  select name into v_before from biztrack.roles
  where id = p_role and business_id = p_business and not is_system and not is_core and not is_default and not is_archived
  for update;
  if not found then raise exception 'Custom workspace role not found'; end if;
  if exists (
    select 1 from biztrack.roles
    where business_id = p_business and not is_system and lower(name) = lower(trim(p_name)) and id <> p_role
  ) then raise exception 'A role with this name already exists'; end if;
  update biztrack.roles set name = trim(p_name) where id = p_role;
  insert into biztrack.audit_logs(business_id, actor_id, action, entity_type, entity_id, metadata)
  values (p_business, auth.uid(), 'role.renamed', 'role', p_role,
    jsonb_build_object('before', v_before, 'after', trim(p_name)));
end
$$;

create or replace function biztrack.archive_role(p_business uuid, p_role uuid)
returns void
language plpgsql security definer
set search_path = pg_catalog, biztrack, auth
as $$
declare v_name text;
begin
  if not biztrack_private.is_owner(p_business) then raise exception 'Owner permission required'; end if;
  select name into v_name from biztrack.roles
  where id = p_role and business_id = p_business and not is_system and not is_core and not is_default and not is_archived
  for update;
  if not found then raise exception 'Custom workspace role not found'; end if;
  if exists (select 1 from biztrack.memberships where business_id = p_business and role_id = p_role and status <> 'removed')
     or exists (select 1 from biztrack.member_roles mr join biztrack.memberships m on m.id = mr.membership_id
                where mr.business_id = p_business and mr.role_id = p_role and m.status <> 'removed')
     or exists (select 1 from biztrack.invitations where business_id = p_business and role_id = p_role and status = 'pending') then
    raise exception 'Reassign employees and invitations before archiving this role';
  end if;
  update biztrack.roles set is_archived = true where id = p_role;
  insert into biztrack.audit_logs(business_id, actor_id, action, entity_type, entity_id, metadata)
  values (p_business, auth.uid(), 'role.archived', 'role', p_role, jsonb_build_object('name', v_name));
end
$$;

create or replace function biztrack.set_role_permissions(
  p_business uuid, p_role uuid, p_permission_keys text[]
) returns void
language plpgsql security definer
set search_path = pg_catalog, biztrack, auth
as $$
declare v_before text[]; v_after text[] := coalesce(p_permission_keys, array[]::text[]);
begin
  if not biztrack_private.is_owner(p_business) then raise exception 'Owner permission required'; end if;
  if cardinality(v_after) > 100 then raise exception 'Too many permissions'; end if;
  if cardinality(v_after) <> (select count(distinct k) from unnest(v_after) k) then raise exception 'Duplicate permission key'; end if;
  if not exists (select 1 from biztrack.roles where id = p_role and business_id = p_business and not is_archived) then
    raise exception 'Role not found or archived';
  end if;
  if exists (
    select 1 from unnest(v_after) k
    left join biztrack.permissions p on p.permission_key = k
    where p.id is null
  ) then raise exception 'Unknown permission key'; end if;
  select coalesce(array_agg(p.permission_key order by p.permission_key), array[]::text[])
  into v_before
  from biztrack.role_permissions rp join biztrack.permissions p on p.id = rp.permission_id
  where rp.role_id = p_role;
  delete from biztrack.role_permissions where role_id = p_role;
  insert into biztrack.role_permissions(role_id, permission_id)
  select p_role, p.id from biztrack.permissions p where p.permission_key = any(v_after);
  insert into biztrack.audit_logs(business_id, actor_id, action, entity_type, entity_id, metadata)
  values (p_business, auth.uid(), 'role.permissions_changed', 'role', p_role,
    jsonb_build_object('before', to_jsonb(v_before), 'after', to_jsonb(v_after)));
end
$$;

create or replace function biztrack.assign_member_roles(
  p_business uuid, p_membership uuid, p_role_ids uuid[]
) returns void
language plpgsql security definer
set search_path = pg_catalog, biztrack, auth
as $$
declare v_roles uuid[] := coalesce(p_role_ids, array[]::uuid[]); v_before uuid[]; v_member uuid;
begin
  if not biztrack_private.is_owner(p_business) then raise exception 'Owner permission required'; end if;
  if cardinality(v_roles) < 1 or cardinality(v_roles) > 20 then raise exception 'Assign between one and twenty roles'; end if;
  if cardinality(v_roles) <> (select count(distinct x) from unnest(v_roles) x) then raise exception 'Duplicate role assignment'; end if;
  select user_id into v_member from biztrack.memberships
  where id = p_membership and business_id = p_business and status <> 'removed' for update;
  if not found then raise exception 'Active workspace membership not found'; end if;
  if exists (select 1 from biztrack.businesses where id = p_business and owner_id = v_member) then
    raise exception 'The workspace Owner is not an employee role';
  end if;
  if exists (
    select 1 from unnest(v_roles) x
    left join biztrack.roles r on r.id = x and r.business_id = p_business and not r.is_archived and not r.is_system
    where r.id is null
  ) then raise exception 'One or more roles do not belong to this workspace'; end if;
  select coalesce(array_agg(role_id order by role_id), array[]::uuid[]) into v_before
  from biztrack.member_roles where membership_id = p_membership;
  update biztrack.memberships set role_id = v_roles[1], updated_at = now()
  where id = p_membership and business_id = p_business;
  delete from biztrack.member_roles where membership_id = p_membership;
  insert into biztrack.member_roles(business_id, membership_id, role_id, assigned_by)
  select p_business, p_membership, x, auth.uid() from unnest(v_roles) x;
  insert into biztrack.audit_logs(business_id, actor_id, action, entity_type, entity_id, metadata)
  values (p_business, auth.uid(), 'member.roles_changed', 'membership', p_membership,
    jsonb_build_object('before', to_jsonb(v_before), 'after', to_jsonb(v_roles)));
end
$$;

-- ---------------------------------------------------------------------------
-- 5. Staff permissions: invite, suspend and manage without privilege escalation
-- ---------------------------------------------------------------------------
create or replace function biztrack.create_invitation(
  p_business uuid, p_email text, p_role uuid, p_token_hash text, p_ttl interval default interval '7 days'
) returns uuid
language plpgsql security definer
set search_path = pg_catalog, biztrack, auth
as $$
declare v_id uuid; v_email text := lower(trim(p_email)); v_actor_membership uuid; v_caller_keys text[];
begin
  if not (biztrack_private.is_owner(p_business)
    or biztrack_private.can(p_business,'staff.invite')
    or biztrack_private.can(p_business,'staff.manage')
    or biztrack_private.can(p_business,'members.manage')) then
    raise exception 'Staff invitation permission denied';
  end if;
  if v_email is null or length(v_email) > 254 or position('@' in v_email) <= 1
     or position('@' in substring(v_email from position('@' in v_email) + 1)) > 0
     or position('.' in split_part(v_email,'@',2)) < 2 or right(v_email,1) = '.' then
    raise exception 'Invalid email';
  end if;
  if p_ttl <= interval '0' or p_ttl > interval '30 days' or length(p_token_hash) <> 64 or p_token_hash ~ '[^0-9a-f]' then
    raise exception 'Invalid token or expiry';
  end if;
  if not exists (select 1 from biztrack.roles where id = p_role and business_id = p_business and not is_archived) then
    raise exception 'Role mismatch';
  end if;
  -- A delegated staff manager cannot invite someone into a role broader than their own access.
  if not biztrack_private.is_owner(p_business) then
    select id into v_actor_membership from biztrack.memberships
    where business_id = p_business and user_id = auth.uid() and status = 'active';
    v_caller_keys := biztrack_private.member_permission_keys(p_business, v_actor_membership);
    if exists (
      select 1 from biztrack.role_permissions rp
      join biztrack.permissions p on p.id = rp.permission_id
      where rp.role_id = p_role and p.permission_key <> all (v_caller_keys)
    ) then
      raise exception 'Cannot invite an employee into a role with broader access than your own';
    end if;
  end if;
  update biztrack.invitations set status = 'expired'
  where business_id = p_business and status = 'pending' and expires_at <= now();
  insert into biztrack.invitations(business_id, email, role_id, token_hash, expires_at, invited_by)
  values (p_business, v_email, p_role, p_token_hash, now() + p_ttl, auth.uid())
  returning id into v_id;
  insert into biztrack.audit_logs(business_id, actor_id, action, entity_type, entity_id, metadata)
  values (p_business, auth.uid(), 'invitation.created', 'invitation', v_id,
    jsonb_build_object('email', v_email, 'role_id', p_role));
  return v_id;
end
$$;

create or replace function biztrack.accept_invitation(p_token_hash text)
returns uuid
language plpgsql security definer
set search_path = pg_catalog, biztrack, auth
as $$
declare v_inv biztrack.invitations%rowtype; v_user uuid := auth.uid();
  v_email text := lower(coalesce(auth.jwt()->>'email',''));
begin
  if v_user is null then raise exception 'Authentication required'; end if;
  select * into v_inv from biztrack.invitations where token_hash = p_token_hash for update;
  if not found or v_inv.status <> 'pending' or v_inv.expires_at <= now() then raise exception 'Invitation unavailable or expired'; end if;
  if v_inv.email <> v_email then raise exception 'Email mismatch'; end if;
  if not exists (
    select 1 from biztrack.roles
    where id = v_inv.role_id and business_id = v_inv.business_id and not is_archived
  ) then raise exception 'Invited role is no longer available'; end if;
  if exists (select 1 from biztrack.memberships where user_id = v_user and status in ('active','suspended')) then
    raise exception 'Existing membership must be resolved first'; end if;
  insert into biztrack.profiles(id, full_name)
  values (v_user, nullif(auth.jwt()->'user_metadata'->>'full_name',''))
  on conflict(id) do nothing;
  insert into biztrack.memberships(business_id, user_id, role_id)
  values (v_inv.business_id, v_user, v_inv.role_id)
  on conflict(business_id, user_id) do update
    set role_id = excluded.role_id, status = 'active', joined_at = now();
  update biztrack.invitations set status = 'accepted', accepted_by = v_user, accepted_at = now() where id = v_inv.id;
  insert into biztrack.audit_logs(business_id, actor_id, action, entity_type, entity_id)
  values (v_inv.business_id, v_user, 'invitation.accepted', 'invitation', v_inv.id);
  return v_inv.business_id;
end
$$;

create or replace function biztrack.revoke_invitation(p_invitation uuid)
returns void
language plpgsql security definer
set search_path = pg_catalog, biztrack, auth
as $$
declare v_business uuid;
begin
  select business_id into v_business from biztrack.invitations where id = p_invitation;
  if v_business is null then raise exception 'Pending invitation not found'; end if;
  if not (biztrack_private.is_owner(v_business)
    or biztrack_private.can(v_business,'staff.invite')
    or biztrack_private.can(v_business,'staff.manage')
    or biztrack_private.can(v_business,'members.manage')) then
    raise exception 'Staff invitation permission denied';
  end if;
  update biztrack.invitations set status = 'revoked' where id = p_invitation and status = 'pending';
  if not found then raise exception 'Pending invitation not found'; end if;
  insert into biztrack.audit_logs(business_id, actor_id, action, entity_type, entity_id)
  values (v_business, auth.uid(), 'invitation.revoked', 'invitation', p_invitation);
end
$$;

create or replace function biztrack.set_member_status(p_business uuid, p_membership uuid, p_status text)
returns void
language plpgsql security definer
set search_path = pg_catalog, biztrack, auth
as $$
declare v_user uuid; v_owner uuid; v_actor uuid := auth.uid();
begin
  if p_status not in ('active','suspended','removed') then raise exception 'Invalid membership status'; end if;
  if not exists (select 1 from biztrack.businesses where id = p_business and status = 'active') then
    raise exception 'Workspace not found';
  end if;
  select user_id into v_user from biztrack.memberships
  where id = p_membership and business_id = p_business for update;
  if not found then raise exception 'Membership not found'; end if;
  select owner_id into v_owner from biztrack.businesses where id = p_business;
  if not biztrack_private.is_owner(p_business) then
    if p_status = 'removed' then
      if not biztrack_private.can(p_business,'staff.manage') then raise exception 'Owner permission required'; end if;
    elsif not (biztrack_private.can(p_business,'staff.suspend') or biztrack_private.can(p_business,'staff.manage')) then
      raise exception 'Owner permission required';
    end if;
    if v_user = v_actor then raise exception 'You cannot change your own staff status'; end if;
    if exists (
      select 1 from unnest(biztrack_private.member_permission_keys(p_business, p_membership)) k
      where k <> all (biztrack_private.member_permission_keys(
        p_business,
        (select id from biztrack.memberships where business_id = p_business and user_id = v_actor and status = 'active')
      ))
    ) then
      raise exception 'Cannot change status of an employee with broader access';
    end if;
  end if;
  if v_user = v_owner then raise exception 'Workspace owner status cannot be changed'; end if;
  update biztrack.memberships set status = p_status, updated_at = now() where id = p_membership;
  insert into biztrack.audit_logs(business_id, actor_id, action, entity_type, entity_id, metadata)
  values (p_business, v_actor, 'member.status_changed', 'membership', p_membership,
    jsonb_build_object('status', p_status, 'member_user_id', v_user));
end
$$;

create or replace function biztrack.set_member_permission(
  p_business uuid, p_membership uuid, p_permission text, p_granted boolean
) returns void
language plpgsql security definer
set search_path = pg_catalog, biztrack, auth
as $$
begin
  if not biztrack_private.is_owner(p_business) then raise exception 'Owner permission required'; end if;
  if not exists (select 1 from biztrack.memberships where id = p_membership and business_id = p_business and status <> 'removed') then
    raise exception 'Membership not found';
  end if;
  if not exists (select 1 from biztrack.permissions where permission_key = p_permission) then
    raise exception 'Unknown permission';
  end if;
  insert into biztrack.member_permissions(membership_id, permission_id, granted, granted_by)
  select p_membership, id, p_granted, auth.uid() from biztrack.permissions where permission_key = p_permission
  on conflict(membership_id, permission_id) do update
    set granted = excluded.granted, granted_by = excluded.granted_by, created_at = now();
  insert into biztrack.audit_logs(business_id, actor_id, action, entity_type, entity_id, metadata)
  values (p_business, auth.uid(), 'member.permission_changed', 'membership', p_membership,
    jsonb_build_object('permission', p_permission, 'granted', p_granted));
end
$$;

-- Staff-page reads are RPC-only so invitations and team records stay off direct table access.
create or replace function biztrack.list_workspace_invitations(p_business uuid)
returns table(
  id uuid, email text, role_name text, status text,
  expires_at timestamptz, created_at timestamptz, invited_by_name text
)
language plpgsql stable security definer
set search_path = pg_catalog, biztrack, biztrack_private, auth
as $$
begin
  if auth.uid() is null then raise exception 'Authentication required'; end if;
  if not (biztrack_private.is_owner(p_business)
    or biztrack_private.can(p_business,'staff.invite')
    or biztrack_private.can(p_business,'staff.manage')
    or biztrack_private.can(p_business,'members.manage')) then
    raise exception 'Staff invitation permission denied';
  end if;
  return query
    select i.id, i.email, r.name as role_name, i.status, i.expires_at, i.created_at,
      coalesce(pr.full_name, 'Workspace member') as invited_by_name
    from biztrack.invitations i
    join biztrack.roles r on r.id = i.role_id
    left join biztrack.profiles pr on pr.id = i.invited_by
    where i.business_id = p_business and i.status = 'pending' and i.expires_at > now()
    order by i.created_at desc;
end
$$;

create or replace function biztrack.list_workspace_team(p_business uuid)
returns table(
  membership_id uuid, user_id uuid, full_name text, status text,
  joined_at timestamptz, role_names text[]
)
language plpgsql stable security definer
set search_path = pg_catalog, biztrack, biztrack_private, auth
as $$
begin
  if auth.uid() is null then raise exception 'Authentication required'; end if;
  if not (biztrack_private.is_owner(p_business)
    or biztrack_private.can(p_business,'staff.invite')
    or biztrack_private.can(p_business,'staff.suspend')
    or biztrack_private.can(p_business,'staff.manage')
    or biztrack_private.can(p_business,'members.manage')) then
    raise exception 'Staff listing permission denied';
  end if;
  return query
    select m.id as membership_id, m.user_id, coalesce(pr.full_name, 'Team member') as full_name,
      m.status, m.joined_at,
      coalesce((
        select array_agg(rr.name order by rr.name)
        from (
          select r.name from biztrack.member_roles mr
          join biztrack.roles r on r.id = mr.role_id and not r.is_archived
          where mr.membership_id = m.id
          union
          select r.name from biztrack.roles r where r.id = m.role_id and not r.is_archived
        ) rr
      ), array[]::text[]) as role_names
    from biztrack.memberships m
    left join biztrack.profiles pr on pr.id = m.user_id
    where m.business_id = p_business and m.status <> 'removed'
    order by m.joined_at;
end
$$;

-- ---------------------------------------------------------------------------
-- 6. Settings permission
-- ---------------------------------------------------------------------------
create or replace function biztrack.set_inventory_enabled(p_business_id uuid, p_enabled boolean)
returns void
language plpgsql security definer
set search_path = pg_catalog, biztrack, biztrack_private, auth
as $$
begin
  if not (biztrack_private.is_owner(p_business_id) or biztrack_private.can(p_business_id,'settings.manage')) then
    raise exception 'Owner permission required';
  end if;
  insert into biztrack.module_settings(business_id, module_key, enabled, updated_by, updated_at)
  values (p_business_id, 'inventory', p_enabled, (select auth.uid()), now())
  on conflict(business_id, module_key) do update
    set enabled = excluded.enabled, updated_by = excluded.updated_by, updated_at = now();
  insert into biztrack.audit_logs(business_id, actor_id, action, entity_type, entity_id, metadata)
  values (p_business_id, (select auth.uid()), 'inventory.toggled', 'module_settings', p_business_id,
    jsonb_build_object('enabled', p_enabled));
end
$$;

-- ---------------------------------------------------------------------------
-- 7. Expense/sales entry permissions by record type
-- ---------------------------------------------------------------------------
create or replace function biztrack.sync_entry(p_mutation_id uuid, p_payload jsonb)
returns jsonb
language plpgsql security definer
set search_path = pg_catalog, biztrack, auth
as $$
declare
  v_business uuid := (p_payload->>'business_id')::uuid;
  v_id uuid := coalesce((p_payload->>'id')::uuid, gen_random_uuid());
  v_type text := p_payload->>'entry_type';
  v_amount numeric(19,4);
  v_entry biztrack.entries%rowtype;
  v_receipt biztrack.sync_receipts%rowtype;
  v_result jsonb;
begin
  if auth.uid() is null then raise exception 'Authentication required'; end if;
  if not (biztrack_private.is_owner(v_business) or biztrack_private.active_member(v_business)) then raise exception 'Workspace denied'; end if;
  if v_type = 'sale' then
    if not (biztrack_private.is_owner(v_business) or biztrack_private.can(v_business,'sales.create')) then
      raise exception 'Sales creation permission denied';
    end if;
  elsif v_type = 'expense' then
    if not (biztrack_private.is_owner(v_business) or biztrack_private.can(v_business,'expenses.create')) then
      raise exception 'Expense creation permission denied';
    end if;
  elsif v_type = 'activity' then
    if not (biztrack_private.is_owner(v_business) or biztrack_private.can(v_business,'entries.create')) then
      raise exception 'Create permission denied';
    end if;
  end if;
  perform pg_advisory_xact_lock(hashtextextended(v_business::text || ':' || p_mutation_id::text,0));
  select * into v_receipt from biztrack.sync_receipts where business_id = v_business and mutation_id = p_mutation_id and actor_id = auth.uid();
  if found then
    if v_receipt.request_payload is distinct from p_payload then raise exception 'Mutation ID reused with different payload'; end if;
    return v_receipt.result;
  end if;
  if v_type not in ('sale','expense','activity') or length(trim(coalesce(p_payload->>'title',''))) not between 1 and 200 then raise exception 'Invalid entry'; end if;
  if v_type = 'activity' then v_amount := null;
  else
    v_amount := (p_payload->>'amount')::numeric;
    if v_amount is null or v_amount <= 0 then raise exception 'Invalid amount'; end if;
  end if;
  insert into biztrack.entries(id, business_id, created_by, client_record_id, entry_type, title, category, amount, currency_code, note, occurred_at)
  values (v_id, v_business, auth.uid(), v_id, v_type, trim(p_payload->>'title'),
    coalesce(nullif(trim(p_payload->>'category'),''), 'General'), v_amount,
    coalesce(upper(p_payload->>'currency_code'), 'KES'), nullif(p_payload->>'note',''),
    coalesce((p_payload->>'occurred_at')::timestamptz, now()))
  on conflict(business_id, client_record_id) do nothing;
  select * into v_entry from biztrack.entries where business_id = v_business and client_record_id = v_id;
  if v_entry.created_by <> auth.uid() or v_entry.entry_type <> v_type or v_entry.title <> trim(p_payload->>'title')
     or v_entry.amount is distinct from v_amount then raise exception 'Record ID collision'; end if;
  v_result := to_jsonb(v_entry);
  insert into biztrack.sync_receipts(business_id, mutation_id, actor_id, entity_id, request_payload, result)
  values (v_business, p_mutation_id, auth.uid(), v_entry.id, p_payload, v_result);
  insert into biztrack.audit_logs(business_id, actor_id, action, entity_type, entity_id)
  values (v_business, auth.uid(), 'entry.created', 'entry', v_entry.id);
  return v_result;
end
$$;

create or replace function biztrack.reverse_entry(
  p_business uuid, p_entry uuid, p_reason text, p_client_record_id uuid
) returns uuid
language plpgsql security definer
set search_path = pg_catalog, biztrack, biztrack_private, auth
as $$
declare v_entry biztrack.entries%rowtype; v_id uuid;
begin
  if auth.uid() is null then raise exception 'Authentication required'; end if;
  if not (biztrack_private.is_owner(p_business) or biztrack_private.active_member(p_business)) then
    raise exception 'Correction permission denied';
  end if;
  select id into v_id from biztrack.financial_reversals where business_id = p_business and client_record_id = p_client_record_id;
  if found then
    if not exists (select 1 from biztrack.financial_reversals
      where id = v_id and original_entry_id = p_entry and reason = trim(p_reason) and created_by = auth.uid()) then
      raise exception 'Reversal mutation ID reused with different payload';
    end if;
    return v_id;
  end if;
  select * into v_entry from biztrack.entries where business_id = p_business and id = p_entry for update;
  if not found or v_entry.entry_type = 'activity' or v_entry.status <> 'posted' then raise exception 'Posted financial entry not found'; end if;
  if not biztrack_private.is_owner(p_business) then
    if v_entry.entry_type = 'expense' then
      if not (biztrack_private.can(p_business,'expenses.correct') or biztrack_private.can(p_business,'entries.correct')) then
        raise exception 'Correction permission denied';
      end if;
    elsif v_entry.entry_type = 'sale' then
      if not (biztrack_private.can(p_business,'sales.correct') or biztrack_private.can(p_business,'entries.correct')) then
        raise exception 'Correction permission denied';
      end if;
    end if;
  end if;
  insert into biztrack.financial_reversals(business_id, original_entry_id, created_by, amount, reason, client_record_id)
  values (p_business, p_entry, auth.uid(), v_entry.amount, trim(p_reason), p_client_record_id) returning id into v_id;
  update biztrack.entries set status = 'reversed' where business_id = p_business and id = p_entry;
  insert into biztrack.audit_logs(business_id, actor_id, action, entity_type, entity_id, metadata)
  values (p_business, auth.uid(), 'entry.reversed', 'entry', p_entry,
    jsonb_build_object('reversal_id', v_id, 'reason', trim(p_reason)));
  return v_id;
end
$$;

create or replace function biztrack.delete_expense(
  p_business uuid, p_entry uuid, p_reason text, p_client_record_id uuid
) returns uuid
language plpgsql security definer
set search_path = pg_catalog, biztrack, biztrack_private, auth
as $$
declare v_entry biztrack.entries%rowtype; v_id uuid;
begin
  if auth.uid() is null then raise exception 'Authentication required'; end if;
  if not (biztrack_private.is_owner(p_business) or biztrack_private.can(p_business,'expenses.delete')) then
    raise exception 'Expense delete permission denied';
  end if;
  if p_client_record_id is null or length(trim(coalesce(p_reason,''))) not between 3 and 500 then
    raise exception 'A reason is required to delete an expense';
  end if;
  select id into v_id from biztrack.financial_reversals where business_id = p_business and client_record_id = p_client_record_id;
  if found then
    if not exists (select 1 from biztrack.financial_reversals
      where id = v_id and original_entry_id = p_entry and reason = trim(p_reason) and created_by = auth.uid()) then
      raise exception 'Delete mutation ID reused with different payload';
    end if;
    return v_id;
  end if;
  select * into v_entry from biztrack.entries
  where business_id = p_business and id = p_entry and entry_type = 'expense' and status = 'posted' for update;
  if not found then raise exception 'Posted expense not found'; end if;
  insert into biztrack.financial_reversals(business_id, original_entry_id, created_by, amount, reason, client_record_id)
  values (p_business, p_entry, auth.uid(), v_entry.amount, trim(p_reason), p_client_record_id) returning id into v_id;
  update biztrack.entries set status = 'reversed' where business_id = p_business and id = p_entry;
  insert into biztrack.audit_logs(business_id, actor_id, action, entity_type, entity_id, metadata)
  values (p_business, auth.uid(), 'expense.deleted', 'entry', p_entry,
    jsonb_build_object('reversal_id', v_id, 'reason', trim(p_reason)));
  return v_id;
end
$$;

-- ---------------------------------------------------------------------------
-- 8. Product and stock-history permissions
-- ---------------------------------------------------------------------------
create or replace function biztrack.update_product(
  p_business uuid,
  p_product uuid,
  p_name text,
  p_sku text default null,
  p_unit text default 'item',
  p_selling_price numeric default null,
  p_cost_price numeric default null
) returns void
language plpgsql security definer
set search_path = pg_catalog, biztrack, biztrack_private, auth
as $$
declare v_before biztrack.products%rowtype; v_changed text[] := array[]::text[];
begin
  if auth.uid() is null then raise exception 'Authentication required'; end if;
  if not (biztrack_private.is_owner(p_business)
    or biztrack_private.can(p_business,'products.edit')
    or biztrack_private.can(p_business,'inventory.manage')) then
    raise exception 'Product edit permission denied';
  end if;
  if length(trim(coalesce(p_name,''))) not between 1 and 160
     or length(trim(coalesce(p_unit,''))) not between 1 and 32
     or p_selling_price is null or p_selling_price <= 0
     or p_cost_price is null or p_cost_price < 0 then
    raise exception 'Invalid product details';
  end if;
  select * into v_before from biztrack.products
  where business_id = p_business and id = p_product for update;
  if not found then raise exception 'Product not found'; end if;
  if v_before.name is distinct from trim(p_name) then v_changed := array_append(v_changed,'name'); end if;
  if v_before.sku is distinct from nullif(trim(p_sku),'') then v_changed := array_append(v_changed,'sku'); end if;
  if v_before.unit is distinct from trim(p_unit) then v_changed := array_append(v_changed,'unit'); end if;
  if v_before.selling_price is distinct from p_selling_price then v_changed := array_append(v_changed,'selling_price'); end if;
  if v_before.cost_price is distinct from p_cost_price then v_changed := array_append(v_changed,'cost_price'); end if;
  update biztrack.products
  set name = trim(p_name), sku = nullif(trim(p_sku),''), unit = trim(p_unit),
      selling_price = p_selling_price, cost_price = p_cost_price, updated_at = now()
  where business_id = p_business and id = p_product;
  insert into biztrack.audit_logs(business_id, actor_id, action, entity_type, entity_id, metadata)
  values (p_business, auth.uid(), 'product.updated', 'product', p_product,
    jsonb_build_object('changed_fields', to_jsonb(v_changed)));
end
$$;

create or replace function biztrack.archive_product(p_business uuid, p_product uuid)
returns void
language plpgsql security definer
set search_path = pg_catalog, biztrack, biztrack_private, auth
as $$
begin
  if auth.uid() is null then raise exception 'Authentication required'; end if;
  if not (biztrack_private.is_owner(p_business)
    or biztrack_private.can(p_business,'products.archive')
    or biztrack_private.can(p_business,'inventory.manage')) then
    raise exception 'Product archive permission denied';
  end if;
  update biztrack.products set is_active = false, updated_at = now()
  where business_id = p_business and id = p_product and is_active;
  if not found then raise exception 'Product not found or already archived'; end if;
  insert into biztrack.audit_logs(business_id, actor_id, action, entity_type, entity_id)
  values (p_business, auth.uid(), 'product.archived', 'product', p_product);
end
$$;

create or replace function biztrack.list_inventory_history(
  p_business uuid,
  p_product uuid default null,
  p_limit integer default 100
) returns table(
  movement_id uuid, product_id uuid, product_name text, movement_type text,
  quantity numeric, reference text, notes text, occurred_at timestamptz,
  recorded_by_name text
)
language plpgsql stable security definer
set search_path = pg_catalog, biztrack, biztrack_private, auth
as $$
begin
  if auth.uid() is null then raise exception 'Authentication required'; end if;
  if not (biztrack_private.is_owner(p_business) or biztrack_private.active_member(p_business)) then
    raise exception 'Workspace access denied';
  end if;
  if not (biztrack_private.is_owner(p_business)
    or biztrack_private.can(p_business,'inventory.read_history')
    or biztrack_private.can(p_business,'inventory.manage')) then
    raise exception 'Stock history permission denied';
  end if;
  if p_limit is null or p_limit < 1 or p_limit > 500 then raise exception 'Invalid stock history limit'; end if;
  return query
    select im.id, im.product_id, p.name, im.movement_type, im.quantity,
      im.reference, im.notes, im.occurred_at, coalesce(pr.full_name,'Team member')
    from biztrack.inventory_movements im
    join biztrack.products p on p.id = im.product_id and p.business_id = im.business_id
    left join biztrack.profiles pr on pr.id = im.created_by
    where im.business_id = p_business
      and (p_product is null or im.product_id = p_product)
    order by im.occurred_at desc, im.created_at desc
    limit p_limit;
end
$$;

-- Sales reversals honor the dedicated sales.reverse permission and keep
-- sales.correct as the compatible correction capability.
create or replace function biztrack.reverse_product_sale(
  p_business uuid, p_sale uuid, p_mutation_id uuid, p_reason text
) returns jsonb
language plpgsql security definer
set search_path = pg_catalog, biztrack, biztrack_private, auth
as $$
declare
  v_sale biztrack.sales%rowtype;
  v_receipt biztrack.sync_receipts%rowtype;
  v_payload jsonb;
  v_result jsonb;
  v_reversal_id uuid;
  v_line record;
begin
  if auth.uid() is null then raise exception 'Authentication required'; end if;
  if not (biztrack_private.is_owner(p_business)
    or biztrack_private.can(p_business,'sales.correct')
    or biztrack_private.can(p_business,'sales.reverse')) then
    raise exception 'Sales correction permission denied';
  end if;
  if p_mutation_id is null or p_sale is null or length(trim(coalesce(p_reason,''))) not between 1 and 500 then
    raise exception 'A sale and reversal reason are required';
  end if;
  if not exists (select 1 from biztrack.module_settings
    where business_id = p_business and module_key = 'inventory' and enabled) then
    raise exception 'Inventory module is disabled for this business';
  end if;

  v_payload := jsonb_build_object('business_id', p_business, 'sale_id', p_sale, 'reason', trim(p_reason));
  perform pg_advisory_xact_lock(hashtextextended(p_business::text || ':' || p_mutation_id::text,0));
  select * into v_receipt from biztrack.sync_receipts
  where business_id = p_business and mutation_id = p_mutation_id;
  if found then
    if v_receipt.actor_id <> auth.uid() or v_receipt.request_payload is distinct from v_payload then
      raise exception 'Mutation ID reused with different payload';
    end if;
    return v_receipt.result;
  end if;

  select * into v_sale from biztrack.sales
  where business_id = p_business and id = p_sale for update;
  if not found or v_sale.status = 'voided' then raise exception 'Posted product sale not found'; end if;
  if v_sale.status not in ('paid','partially_paid','open') then raise exception 'Sale cannot be reversed'; end if;
  if not exists (select 1 from biztrack.sale_items
    where business_id = p_business and sale_id = p_sale and product_id is not null) then
    raise exception 'Sale has no product lines to reverse';
  end if;

  insert into biztrack.financial_adjustments(
    business_id, original_sale_id, created_by, amount, reason, client_record_id
  ) values (
    p_business, p_sale, auth.uid(), greatest(v_sale.total_amount,0), trim(p_reason), p_mutation_id
  ) returning id into v_reversal_id;

  for v_line in
    select product_id, sum(quantity)::numeric(19,4) as quantity
    from biztrack.sale_items
    where business_id = p_business and sale_id = p_sale and product_id is not null
    group by product_id order by product_id
  loop
    perform 1 from biztrack.products
    where business_id = p_business and id = v_line.product_id for update;
    if not found then raise exception 'Sale product no longer exists'; end if;
    insert into biztrack.inventory_movements(
      business_id, product_id, created_by, movement_type, quantity, reference, notes, client_record_id, occurred_at
    ) values (
      p_business, v_line.product_id, auth.uid(), 'returned', v_line.quantity,
      'Reversal ' || v_reversal_id::text, trim(p_reason), gen_random_uuid(), now()
    );
  end loop;

  update biztrack.sales set status = 'voided', updated_at = now()
  where business_id = p_business and id = p_sale;

  v_result := jsonb_build_object('reversal_id', v_reversal_id, 'sale_id', p_sale,
    'business_id', p_business, 'status', 'voided', 'restored_lines',
    (select count(*) from biztrack.sale_items where business_id = p_business and sale_id = p_sale and product_id is not null),
    'restored_quantity', (select coalesce(sum(quantity),0) from biztrack.sale_items
      where business_id = p_business and sale_id = p_sale and product_id is not null));
  insert into biztrack.sync_receipts(business_id, mutation_id, actor_id, entity_id, request_payload, result)
  values (p_business, p_mutation_id, auth.uid(), v_reversal_id, v_payload, v_result);
  insert into biztrack.audit_logs(business_id, actor_id, action, entity_type, entity_id, metadata)
  values (p_business, auth.uid(), 'product_sale.reversed', 'sale', p_sale,
    v_result || jsonb_build_object('reason', trim(p_reason)));
  return v_result;
end
$$;

-- ---------------------------------------------------------------------------
-- 9. Platform-level Developer role (separate from every workspace)
-- ---------------------------------------------------------------------------
create table if not exists biztrack_private.platform_role_assignments (
  user_id uuid primary key references auth.users(id) on delete cascade,
  role_code text not null check (role_code in ('DEVELOPER')),
  status text not null default 'active' check (status in ('active','revoked')),
  verification_note text not null check (length(trim(verification_note)) between 3 and 500),
  assigned_at timestamptz not null default now(),
  assigned_by uuid references auth.users(id) on delete set null,
  revoked_at timestamptz,
  revoked_by uuid references auth.users(id) on delete set null
);
alter table biztrack_private.platform_role_assignments enable row level security;
revoke all on biztrack_private.platform_role_assignments from public, anon, authenticated;

create table if not exists biztrack_private.developer_access_grants (
  id uuid primary key default gen_random_uuid(),
  business_id uuid not null references biztrack.businesses(id) on delete cascade,
  developer_user_id uuid not null references auth.users(id) on delete cascade,
  scope text not null check (scope in ('diagnostics')),
  reason text not null check (length(trim(reason)) between 3 and 500),
  granted_by uuid not null references auth.users(id) on delete restrict,
  created_at timestamptz not null default now(),
  expires_at timestamptz not null,
  revoked_at timestamptz,
  check (expires_at > created_at)
);
create index if not exists developer_access_grants_lookup_idx
  on biztrack_private.developer_access_grants(business_id, developer_user_id, scope)
  where revoked_at is null;
alter table biztrack_private.developer_access_grants enable row level security;
revoke all on biztrack_private.developer_access_grants from public, anon, authenticated;

create table if not exists biztrack_private.platform_audit_log (
  id uuid primary key default gen_random_uuid(),
  actor_id uuid,
  action text not null,
  target_user_id uuid,
  metadata jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now()
);
alter table biztrack_private.platform_audit_log enable row level security;
revoke all on biztrack_private.platform_audit_log from public, anon, authenticated;

create or replace function biztrack_private.is_developer()
returns boolean
language sql stable security definer
set search_path = pg_catalog, biztrack_private, auth
as $$
  select exists (
    select 1
    from biztrack_private.platform_role_assignments a
    join auth.users u on u.id = a.user_id
    where a.user_id = (select auth.uid())
      and a.role_code = 'DEVELOPER'
      and a.status = 'active'
      and u.email_confirmed_at is not null
  )
$$;

create or replace function biztrack_private.user_is_verified_developer(p_user uuid)
returns boolean
language sql stable security definer
set search_path = pg_catalog, biztrack_private
as $$
  select exists (
    select 1
    from biztrack_private.platform_role_assignments a
    join auth.users u on u.id = a.user_id
    where a.user_id = p_user
      and a.role_code = 'DEVELOPER'
      and a.status = 'active'
      and u.email_confirmed_at is not null
  )
$$;

-- Service-role-only platform administration. Platform staff verify the
-- Supabase Auth identity first, then assign with a note recording the evidence.
create or replace function biztrack.platform_assign_developer(
  p_user uuid, p_role text, p_verification_note text
) returns void
language plpgsql security definer
set search_path = pg_catalog, biztrack, biztrack_private, auth
as $$
declare v_email text; v_confirmed timestamptz;
begin
  if p_role is distinct from 'DEVELOPER' then raise exception 'Unsupported platform role'; end if;
  if length(trim(coalesce(p_verification_note,''))) not between 3 and 500 then
    raise exception 'A verification note is required';
  end if;
  select email, email_confirmed_at into v_email, v_confirmed from auth.users where id = p_user;
  if v_email is null then raise exception 'Supabase Auth identity not found'; end if;
  if v_confirmed is null then raise exception 'Supabase Auth identity is not verified'; end if;
  -- Audited workspace diagnostics attribute the actor through biztrack.profiles.
  insert into biztrack.profiles(id, full_name)
  values (p_user, nullif(trim(v_email),'')) on conflict(id) do nothing;
  insert into biztrack_private.platform_role_assignments(
    user_id, role_code, status, verification_note, assigned_by
  ) values (p_user, 'DEVELOPER', 'active', trim(p_verification_note), auth.uid())
  on conflict(user_id) do update
    set role_code = 'DEVELOPER', status = 'active', verification_note = excluded.verification_note,
        assigned_at = now(), assigned_by = auth.uid(), revoked_at = null, revoked_by = null;
  insert into biztrack_private.platform_audit_log(actor_id, action, target_user_id, metadata)
  values (auth.uid(), 'platform_role.developer_assigned', p_user,
    jsonb_build_object('verification_note', trim(p_verification_note)));
end
$$;

create or replace function biztrack.platform_revoke_developer(p_user uuid, p_reason text)
returns void
language plpgsql security definer
set search_path = pg_catalog, biztrack, biztrack_private, auth
as $$
begin
  if length(trim(coalesce(p_reason,''))) not between 3 and 500 then raise exception 'A reason is required'; end if;
  update biztrack_private.platform_role_assignments
  set status = 'revoked', revoked_at = now(), revoked_by = auth.uid()
  where user_id = p_user and status = 'active';
  if not found then raise exception 'Active developer assignment not found'; end if;
  update biztrack_private.developer_access_grants
  set revoked_at = now()
  where developer_user_id = p_user and revoked_at is null;
  insert into biztrack_private.platform_audit_log(actor_id, action, target_user_id, metadata)
  values (auth.uid(), 'platform_role.developer_revoked', p_user, jsonb_build_object('reason', trim(p_reason)));
end
$$;

create or replace function biztrack.my_platform_role()
returns table(role_code text, status text)
language sql stable security definer
set search_path = pg_catalog, biztrack_private, auth
as $$
  select a.role_code, a.status
  from biztrack_private.platform_role_assignments a
  where a.user_id = (select auth.uid())
$$;

-- Owner-authorized, scoped, expiring technical access. It never grants general
-- workspace read access and only exposes non-financial diagnostics.
create or replace function biztrack.grant_developer_access(
  p_business uuid,
  p_developer uuid,
  p_scope text,
  p_reason text,
  p_ttl interval default interval '1 day'
) returns uuid
language plpgsql security definer
set search_path = pg_catalog, biztrack, biztrack_private, auth
as $$
declare v_id uuid;
begin
  if not biztrack_private.is_owner(p_business) then raise exception 'Owner permission required'; end if;
  if p_scope is distinct from 'diagnostics' then raise exception 'Unsupported developer access scope'; end if;
  if not biztrack_private.user_is_verified_developer(p_developer) then
    raise exception 'Developer identity is not verified';
  end if;
  if length(trim(coalesce(p_reason,''))) not between 3 and 500 then raise exception 'A reason is required'; end if;
  if p_ttl is null or p_ttl <= interval '0' or p_ttl > interval '7 days' then
    raise exception 'Developer access must expire within 7 days';
  end if;
  insert into biztrack_private.developer_access_grants(
    business_id, developer_user_id, scope, reason, granted_by, expires_at
  ) values (p_business, p_developer, p_scope, trim(p_reason), auth.uid(), now() + p_ttl)
  returning id into v_id;
  insert into biztrack.audit_logs(business_id, actor_id, action, entity_type, entity_id, metadata)
  values (p_business, auth.uid(), 'developer.access_granted', 'developer_grant', v_id,
    jsonb_build_object('developer_user_id', p_developer, 'scope', p_scope,
      'reason', trim(p_reason), 'expires_at', now() + p_ttl));
  return v_id;
end
$$;

create or replace function biztrack.revoke_developer_access(p_business uuid, p_grant uuid)
returns void
language plpgsql security definer
set search_path = pg_catalog, biztrack, biztrack_private, auth
as $$
declare v_developer uuid; v_scope text;
begin
  if not biztrack_private.is_owner(p_business) then raise exception 'Owner permission required'; end if;
  update biztrack_private.developer_access_grants
  set revoked_at = now()
  where id = p_grant and business_id = p_business and revoked_at is null
  returning developer_user_id, scope into v_developer, v_scope;
  if not found then raise exception 'Active developer grant not found'; end if;
  insert into biztrack.audit_logs(business_id, actor_id, action, entity_type, entity_id, metadata)
  values (p_business, auth.uid(), 'developer.access_revoked', 'developer_grant', p_grant,
    jsonb_build_object('developer_user_id', v_developer, 'scope', v_scope));
end
$$;

create or replace function biztrack.list_developer_access(p_business uuid)
returns table(
  grant_id uuid, developer_user_id uuid, developer_email text, scope text,
  reason text, created_at timestamptz, expires_at timestamptz, revoked_at timestamptz
)
language plpgsql stable security definer
set search_path = pg_catalog, biztrack, biztrack_private, auth
as $$
begin
  if not biztrack_private.is_owner(p_business) then raise exception 'Owner permission required'; end if;
  return query
    select g.id, g.developer_user_id, u.email::text, g.scope, g.reason,
      g.created_at, g.expires_at, g.revoked_at
    from biztrack_private.developer_access_grants g
    left join auth.users u on u.id = g.developer_user_id
    where g.business_id = p_business
    order by g.created_at desc
    limit 50;
end
$$;

create or replace function biztrack.developer_workspace_diagnostics(p_business uuid)
returns jsonb
language plpgsql security definer
set search_path = pg_catalog, biztrack, biztrack_private, auth
as $$
declare v_result jsonb;
begin
  if auth.uid() is null or not biztrack_private.is_developer() then
    raise exception 'Developer access required';
  end if;
  if not exists (
    select 1 from biztrack_private.developer_access_grants g
    where g.business_id = p_business and g.developer_user_id = auth.uid()
      and g.scope = 'diagnostics' and g.revoked_at is null and g.expires_at > now()
  ) then
    raise exception 'Scoped developer access required';
  end if;
  select jsonb_build_object(
    'business_id', b.id,
    'inventory_module_enabled', coalesce((select enabled from biztrack.module_settings
      where business_id = b.id and module_key = 'inventory'), false),
    'active_employee_count', (select count(*) from biztrack.memberships
      where business_id = b.id and status = 'active'),
    'pending_invitation_count', (select count(*) from biztrack.invitations
      where business_id = b.id and status = 'pending' and expires_at > now()),
    'checked_at', now()
  ) into v_result
  from biztrack.businesses b where b.id = p_business;
  if v_result is null then raise exception 'Workspace not found'; end if;
  insert into biztrack.profiles(id) values (auth.uid()) on conflict(id) do nothing;
  insert into biztrack.audit_logs(business_id, actor_id, action, entity_type, entity_id, metadata)
  values (p_business, auth.uid(), 'developer.access_used', 'business', p_business,
    jsonb_build_object('scope', 'diagnostics'));
  return v_result;
end
$$;

-- ---------------------------------------------------------------------------
-- 10. Function privileges
-- ---------------------------------------------------------------------------
revoke all on all functions in schema biztrack, biztrack_private from public, anon;

-- Internal helpers stay callable only from SECURITY DEFINER code.
revoke all on function biztrack_private.member_permission_keys(uuid, uuid) from authenticated;
revoke all on function biztrack_private.role_permission_keys(uuid) from authenticated;

grant execute on function biztrack.duplicate_role(uuid, uuid, text) to authenticated;
grant execute on function biztrack.delete_expense(uuid, uuid, text, uuid) to authenticated;
grant execute on function biztrack.update_product(uuid, uuid, text, text, text, numeric, numeric) to authenticated;
grant execute on function biztrack.archive_product(uuid, uuid) to authenticated;
grant execute on function biztrack.list_inventory_history(uuid, uuid, integer) to authenticated;
grant execute on function biztrack.list_workspace_invitations(uuid) to authenticated;
grant execute on function biztrack.list_workspace_team(uuid) to authenticated;
grant execute on function biztrack.my_platform_role() to authenticated;
grant execute on function biztrack.grant_developer_access(uuid, uuid, text, text, interval) to authenticated;
grant execute on function biztrack.revoke_developer_access(uuid, uuid) to authenticated;
grant execute on function biztrack.list_developer_access(uuid) to authenticated;
grant execute on function biztrack.developer_workspace_diagnostics(uuid) to authenticated;
grant execute on function biztrack_private.is_developer() to authenticated;

-- Platform role assignment is reserved for server-side service-role tooling.
grant usage on schema biztrack to service_role;
revoke all on function biztrack.platform_assign_developer(uuid, text, text) from public, anon, authenticated;
revoke all on function biztrack.platform_revoke_developer(uuid, text) from public, anon, authenticated;
grant execute on function biztrack.platform_assign_developer(uuid, text, text) to service_role;
grant execute on function biztrack.platform_revoke_developer(uuid, text) to service_role;

commit;
