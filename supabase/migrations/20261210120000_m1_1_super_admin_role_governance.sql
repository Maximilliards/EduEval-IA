-- M1.1: reserve every role grant/revocation to an active super_admin.
-- This corrective migration replaces the function from M1 without rewriting it.

begin;

create or replace function public.manage_user_role(
  p_target_user_id uuid,
  p_role_code text,
  p_action text,
  p_reason text
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_event_id uuid;
begin
  if v_actor is null then
    raise exception using errcode = '42501', message = 'Authentication required';
  end if;

  -- Reject every non-super_admin before it can enter the governance lock.
  if not private.has_role('super_admin') then
    raise exception using errcode = '42501', message = 'Not authorized to manage roles';
  end if;

  if p_target_user_id is null or p_role_code is null then
    raise exception using errcode = '22004', message = 'Target user and role are required';
  end if;
  if p_action is null or p_action not in ('grant', 'revoke') then
    raise exception using errcode = '22023', message = 'Action must be grant or revoke';
  end if;
  if p_reason is null or btrim(p_reason) = '' then
    raise exception using errcode = '22023', message = 'A non-empty reason is required';
  end if;
  if not exists (
    select 1 from public.roles r where r.code = p_role_code
  ) then
    raise exception using errcode = '22023', message = 'Unknown role';
  end if;

  -- Serialize all role mutations and re-check authority after waiting.
  perform pg_catalog.pg_advisory_xact_lock(740291, 1);
  -- Row locks also prevent stale repeatable-read snapshots from revoking the
  -- final active super_admin after a concurrent transaction commits.
  perform ur.id
    from public.user_roles ur
    where ur.role_code = 'super_admin'
      and ur.revoked_at is null
    order by ur.user_id
    for update;

  if not private.has_role('super_admin') then
    raise exception using errcode = '42501', message = 'Not authorized to manage roles';
  end if;

  if p_action = 'grant' and p_target_user_id = v_actor and p_role_code = 'super_admin' then
    raise exception using errcode = '42501', message = 'Self-assignment of super_admin is forbidden';
  end if;

  if p_action = 'grant' then
    insert into public.user_roles (user_id, role_code, granted_by)
    values (p_target_user_id, p_role_code, v_actor)
    on conflict (user_id, role_code) where revoked_at is null do nothing;
    if not found then
      raise exception using errcode = '23505', message = 'Role is already active for this user';
    end if;
  else
    if not exists (
      select 1
      from public.user_roles ur
      where ur.user_id = p_target_user_id
        and ur.role_code = p_role_code
        and ur.revoked_at is null
    ) then
      raise exception using errcode = 'P0002', message = 'No active role assignment found';
    end if;

    if p_role_code = 'super_admin'
      and (
        select count(*)
        from public.user_roles ur
        where ur.role_code = 'super_admin'
          and ur.revoked_at is null
      ) <= 1 then
      raise exception using errcode = '23514', message = 'At least one super_admin must remain active';
    end if;

    update public.user_roles
      set revoked_at = now(), revoked_by = v_actor
      where user_id = p_target_user_id
        and role_code = p_role_code
        and revoked_at is null;
    if not found then
      raise exception using errcode = 'P0002', message = 'No active role assignment found';
    end if;
  end if;

  insert into public.role_change_events (actor_user_id, target_user_id, role_code, action, reason)
  values (v_actor, p_target_user_id, p_role_code, p_action, btrim(p_reason))
  returning id into v_event_id;

  return v_event_id;
end;
$$;

revoke all on function public.manage_user_role(uuid, text, text, text)
  from public, anon, authenticated, service_role;
grant execute on function public.manage_user_role(uuid, text, text, text)
  to authenticated;

comment on function public.manage_user_role(uuid, text, text, text) is
  'M1.1: only an active super_admin may grant or revoke any application role.';

commit;
