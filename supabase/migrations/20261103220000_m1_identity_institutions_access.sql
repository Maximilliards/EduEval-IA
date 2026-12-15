-- M1: identity, declarative institutional affiliations, roles, and role audit.
-- Apply only after review and explicit approval. No pedagogical content is stored here.

begin;

create schema if not exists private;
revoke all on schema private from public, anon;
grant usage on schema private to authenticated;

create table public.profiles (
  id uuid primary key references auth.users (id) on delete cascade,
  display_name text,
  first_name text,
  last_name text,
  professional_identifier text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint profiles_display_name_nonblank check (display_name is null or btrim(display_name) <> ''),
  constraint profiles_first_name_nonblank check (first_name is null or btrim(first_name) <> ''),
  constraint profiles_last_name_nonblank check (last_name is null or btrim(last_name) <> ''),
  constraint profiles_professional_identifier_nonblank check (
    professional_identifier is null or btrim(professional_identifier) <> ''
  )
);

create unique index profiles_professional_identifier_unique
  on public.profiles (professional_identifier)
  where professional_identifier is not null;

create table public.roles (
  code text primary key,
  description text not null,
  constraint roles_code_valid check (code in (
    'teacher', 'system_admin', 'super_admin', 'technical_admin', 'commercial_admin', 'support_admin'
  ))
);

insert into public.roles (code, description) values
  ('teacher', 'Enseignant'),
  ('system_admin', 'Administration opérationnelle du système'),
  ('super_admin', 'Gouvernance globale des rôles privilégiés'),
  ('technical_admin', 'Administration technique'),
  ('commercial_admin', 'Administration commerciale'),
  ('support_admin', 'Support utilisateur')
on conflict (code) do nothing;

create table public.user_roles (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users (id) on delete cascade,
  role_code text not null references public.roles (code) on delete restrict,
  granted_by uuid references auth.users (id) on delete set null,
  granted_at timestamptz not null default now(),
  revoked_by uuid references auth.users (id) on delete set null,
  revoked_at timestamptz,
  constraint user_roles_revocation_pair check ((revoked_at is null) = (revoked_by is null))
);

create unique index user_roles_one_active_assignment
  on public.user_roles (user_id, role_code)
  where revoked_at is null;
create index user_roles_active_by_role
  on public.user_roles (role_code, user_id)
  where revoked_at is null;

create table public.institutions (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  kind text not null,
  created_at timestamptz not null default now(),
  constraint institutions_name_nonblank check (btrim(name) <> ''),
  constraint institutions_kind_valid check (kind in ('university', 'ipes'))
);

create table public.user_institutions (
  user_id uuid not null references auth.users (id) on delete cascade,
  institution_id uuid not null references public.institutions (id) on delete restrict,
  declared_at timestamptz not null default now(),
  primary key (user_id, institution_id)
);
create index user_institutions_by_institution
  on public.user_institutions (institution_id, user_id);

-- These event rows intentionally retain UUID snapshots without user FKs, so account deletion
-- does not erase who performed or received a privileged role change.
create table public.role_change_events (
  id uuid primary key default gen_random_uuid(),
  actor_user_id uuid,
  target_user_id uuid not null,
  role_code text not null references public.roles (code) on delete restrict,
  action text not null,
  reason text not null,
  occurred_at timestamptz not null default now(),
  constraint role_change_action_valid check (action in ('grant', 'revoke')),
  constraint role_change_reason_nonblank check (btrim(reason) <> '')
);
create index role_change_events_by_target_time
  on public.role_change_events (target_user_id, occurred_at desc);

alter table public.profiles enable row level security;
alter table public.roles enable row level security;
alter table public.user_roles enable row level security;
alter table public.institutions enable row level security;
alter table public.user_institutions enable row level security;
alter table public.role_change_events enable row level security;

revoke all on public.profiles, public.roles, public.user_roles,
  public.institutions, public.user_institutions, public.role_change_events
  from public, anon, service_role;
revoke all on public.profiles, public.roles, public.user_roles,
  public.institutions, public.user_institutions, public.role_change_events
  from authenticated;

grant select on public.profiles to authenticated;
grant update (display_name, first_name, last_name, professional_identifier)
  on public.profiles to authenticated;
grant select on public.roles to authenticated;
grant select on public.user_roles to authenticated;
grant select on public.institutions to authenticated;
grant select, insert, delete on public.user_institutions to authenticated;
grant select on public.role_change_events to authenticated;

create or replace function private.has_role(p_role_code text)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1 from public.user_roles ur
    where ur.user_id = (select auth.uid())
      and ur.role_code = p_role_code
      and ur.revoked_at is null
  );
$$;
revoke all on function private.has_role(text) from public, anon, service_role;
grant execute on function private.has_role(text) to authenticated;

create policy profiles_select_self on public.profiles
  for select to authenticated using ((select auth.uid()) = id);
create policy profiles_update_self on public.profiles
  for update to authenticated
  using ((select auth.uid()) = id)
  with check ((select auth.uid()) = id);

create policy roles_select_authenticated on public.roles
  for select to authenticated using (true);

create policy user_roles_select_self_or_governor on public.user_roles
  for select to authenticated
  using ((select auth.uid()) = user_id or (select private.has_role('super_admin')));

create policy institutions_select_authenticated on public.institutions
  for select to authenticated using (true);

create policy user_institutions_select_self on public.user_institutions
  for select to authenticated using ((select auth.uid()) = user_id);
create policy user_institutions_insert_self on public.user_institutions
  for insert to authenticated
  with check (
    (select auth.uid()) = user_id
    and exists (select 1 from public.institutions i where i.id = institution_id)
  );
create policy user_institutions_delete_self on public.user_institutions
  for delete to authenticated using ((select auth.uid()) = user_id);

create policy role_change_events_select_super_admin on public.role_change_events
  for select to authenticated using ((select private.has_role('super_admin')));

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
  v_is_super_admin boolean;
  v_is_system_admin boolean;
begin
  if v_actor is null then
    raise exception using errcode = '42501', message = 'Authentication required';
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
  if not exists (select 1 from public.roles r where r.code = p_role_code) then
    raise exception using errcode = '22023', message = 'Unknown role';
  end if;
  -- Serialize governance mutations so concurrent revocations cannot remove the last governor.
  perform pg_catalog.pg_advisory_xact_lock(740291, 1);
  if p_action = 'grant' and p_target_user_id = v_actor and p_role_code = 'super_admin' then
    raise exception using errcode = '42501', message = 'Self-assignment of super_admin is forbidden';
  end if;

  v_is_super_admin := private.has_role('super_admin');
  v_is_system_admin := private.has_role('system_admin');
  if not v_is_super_admin and not (v_is_system_admin and p_role_code in ('support_admin', 'commercial_admin')) then
    raise exception using errcode = '42501', message = 'Not authorized to manage this role';
  end if;

  if p_action = 'grant' then
    insert into public.user_roles (user_id, role_code, granted_by)
    values (p_target_user_id, p_role_code, v_actor)
    on conflict (user_id, role_code) where revoked_at is null do nothing;
    if not found then
      raise exception using errcode = '23505', message = 'Role is already active for this user';
    end if;
  else
    update public.user_roles
      set revoked_at = now(), revoked_by = v_actor
      where user_id = p_target_user_id and role_code = p_role_code and revoked_at is null;
    if not found then
      raise exception using errcode = 'P0002', message = 'No active role assignment found';
    end if;
    if p_role_code = 'super_admin'
      and (select count(*) from public.user_roles ur
           where ur.role_code = 'super_admin' and ur.revoked_at is null) = 0 then
      raise exception using errcode = '23514', message = 'At least one super_admin must remain active';
    end if;
  end if;

  insert into public.role_change_events (actor_user_id, target_user_id, role_code, action, reason)
  values (v_actor, p_target_user_id, p_role_code, p_action, btrim(p_reason))
  returning id into v_event_id;
  return v_event_id;
end;
$$;
revoke all on function public.manage_user_role(uuid, text, text, text) from public, anon, service_role;
grant execute on function public.manage_user_role(uuid, text, text, text) to authenticated;

create or replace function private.prevent_last_super_admin_deletion()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform pg_catalog.pg_advisory_xact_lock(740291, 1);
  if exists (
    select 1 from public.user_roles ur
    where ur.user_id = old.id and ur.role_code = 'super_admin' and ur.revoked_at is null
  ) and (select count(*) from public.user_roles ur
         where ur.role_code = 'super_admin' and ur.revoked_at is null) = 1 then
    raise exception using errcode = '23514', message = 'Cannot delete the last active super_admin account';
  end if;
  return old;
end;
$$;
revoke all on function private.prevent_last_super_admin_deletion() from public, anon, authenticated, service_role;
create trigger auth_users_prevent_last_super_admin_deletion
  before delete on auth.users
  for each row execute function private.prevent_last_super_admin_deletion();

create or replace function private.handle_new_auth_user()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  insert into public.profiles (id, display_name, first_name, last_name)
  values (
    new.id,
    nullif(btrim(new.raw_user_meta_data ->> 'display_name'), ''),
    nullif(btrim(new.raw_user_meta_data ->> 'first_name'), ''),
    nullif(btrim(new.raw_user_meta_data ->> 'last_name'), '')
  );
  return new;
end;
$$;
revoke all on function private.handle_new_auth_user() from public, anon, authenticated, service_role;
create trigger on_auth_user_created_create_profile
  after insert on auth.users
  for each row execute function private.handle_new_auth_user();

create or replace function public.set_profile_updated_at()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  new.updated_at := now();
  return new;
end;
$$;
revoke all on function public.set_profile_updated_at() from public, anon, authenticated, service_role;
create trigger profiles_set_updated_at
  before update on public.profiles
  for each row execute function public.set_profile_updated_at();

commit;
