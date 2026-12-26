-- Signed-in members resolve their own effective access for one workspace:
-- Owner authority, membership status, assigned role names and the combined
-- permission keys (role grants plus individual allow/deny overrides).
-- The function only ever describes the calling account, so it is safe for any
-- authenticated user and does not expose other members' roles or overrides.
begin;

create or replace function biztrack.my_workspace_access(p_business uuid)
returns table (
  is_owner boolean,
  membership_status text,
  role_names text[],
  permissions text[]
)
language plpgsql
stable
security definer
set search_path = pg_catalog, biztrack, biztrack_private, auth
as $$
declare
  v_user uuid := auth.uid();
  v_membership biztrack.memberships%rowtype;
begin
  if v_user is null then
    raise exception 'Authentication required';
  end if;

  if exists (
    select 1 from biztrack.businesses b
    where b.id = p_business and b.owner_id = v_user and b.status = 'active'
  ) then
    return query
      select true,
             'active'::text,
             array['Owner']::text[],
             coalesce(
               (select array_agg(p.permission_key order by p.permission_key) from biztrack.permissions p),
               array[]::text[]
             );
    return;
  end if;

  select m.* into v_membership
  from biztrack.memberships m
  where m.business_id = p_business and m.user_id = v_user;

  if v_membership.id is null then
    return query select false, 'none'::text, array[]::text[], array[]::text[];
    return;
  end if;

  if v_membership.status <> 'active'
     or not exists (
       select 1 from biztrack.businesses b where b.id = p_business and b.status = 'active'
     ) then
    return query select false, v_membership.status, array[]::text[], array[]::text[];
    return;
  end if;

  return query
    select false,
           'active'::text,
           coalesce((
             select array_agg(distinct r.name order by r.name)
             from biztrack.roles r
             where r.business_id = p_business
               and not r.is_archived
               and (
                 r.id = v_membership.role_id
                 or exists (
                   select 1 from biztrack.member_roles mr
                   where mr.business_id = p_business
                     and mr.membership_id = v_membership.id
                     and mr.role_id = r.id
                 )
               )
           ), array[]::text[]),
           biztrack_private.member_permission_keys(p_business, v_membership.id);
end;
$$;

revoke all on function biztrack.my_workspace_access(uuid) from public, anon;
grant execute on function biztrack.my_workspace_access(uuid) to authenticated;

commit;
