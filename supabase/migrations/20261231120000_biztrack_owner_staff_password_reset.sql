-- Owner-managed staff password resets.
-- The database authorises the request and records the audit trail; the
-- admin-set-staff-password Edge Function performs the Auth password update.

create or replace function biztrack.owner_authorize_staff_password_reset(p_business uuid, p_membership uuid)
returns uuid
language plpgsql security definer
set search_path = pg_catalog, biztrack, auth
as $$
declare v_user uuid; v_owner uuid;
begin
  if auth.uid() is null then raise exception 'Authentication required'; end if;
  if not exists (select 1 from biztrack.businesses where id = p_business and status = 'active') then
    raise exception 'Workspace not found';
  end if;
  if not biztrack_private.is_owner(p_business) then raise exception 'Owner permission required'; end if;
  select m.user_id into v_user from biztrack.memberships m
  where m.id = p_membership and m.business_id = p_business and m.status <> 'removed';
  if not found then raise exception 'Employee not found'; end if;
  select owner_id into v_owner from biztrack.businesses where id = p_business;
  if v_user = v_owner or v_user = auth.uid() then
    raise exception 'The workspace owner password is managed from the owner account';
  end if;
  return v_user;
end
$$;

create or replace function biztrack.owner_record_staff_password_reset(p_business uuid, p_membership uuid)
returns void
language plpgsql security definer
set search_path = pg_catalog, biztrack, auth
as $$
declare v_user uuid;
begin
  v_user := biztrack.owner_authorize_staff_password_reset(p_business, p_membership);
  insert into biztrack.audit_logs(business_id, actor_id, action, entity_type, entity_id, metadata)
  values (p_business, auth.uid(), 'member.password_reset', 'membership', p_membership,
    jsonb_build_object('member_user_id', v_user, 'method', 'owner_set'));
end
$$;

revoke all on function biztrack.owner_authorize_staff_password_reset(uuid, uuid) from public, anon;
revoke all on function biztrack.owner_record_staff_password_reset(uuid, uuid) from public, anon;
grant execute on function biztrack.owner_authorize_staff_password_reset(uuid, uuid) to authenticated;
grant execute on function biztrack.owner_record_staff_password_reset(uuid, uuid) to authenticated;
