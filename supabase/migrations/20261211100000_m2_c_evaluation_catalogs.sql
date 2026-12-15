-- M2-C: independent, extensible evaluation type and session catalogues.
-- Depends only on M1 identity/affiliations; does not create exam tables or proposals.
begin;

create table public.evaluation_types (
  id uuid primary key default gen_random_uuid(),
  institution_id uuid references public.institutions(id) on delete restrict,
  code text not null,
  label text not null,
  status text not null default 'active',
  created_by uuid default auth.uid() references public.profiles(id) on delete set null,
  created_at timestamptz not null default pg_catalog.now(),
  constraint evaluation_types_code_nonblank check (pg_catalog.btrim(code) <> ''),
  constraint evaluation_types_label_nonblank check (pg_catalog.btrim(label) <> ''),
  constraint evaluation_types_status_check check (status in ('active', 'inactive'))
);
create unique index evaluation_types_global_code_unique
  on public.evaluation_types(pg_catalog.lower(pg_catalog.btrim(code)))
  where institution_id is null;
create unique index evaluation_types_institution_code_unique
  on public.evaluation_types(institution_id, pg_catalog.lower(pg_catalog.btrim(code)))
  where institution_id is not null;
create index evaluation_types_by_institution_status
  on public.evaluation_types(institution_id, status, label);

create table public.evaluation_sessions (
  id uuid primary key default gen_random_uuid(),
  institution_id uuid references public.institutions(id) on delete restrict,
  code text not null,
  label text not null,
  status text not null default 'active',
  created_by uuid default auth.uid() references public.profiles(id) on delete set null,
  created_at timestamptz not null default pg_catalog.now(),
  constraint evaluation_sessions_code_nonblank check (pg_catalog.btrim(code) <> ''),
  constraint evaluation_sessions_label_nonblank check (pg_catalog.btrim(label) <> ''),
  constraint evaluation_sessions_status_check check (status in ('active', 'inactive'))
);
create unique index evaluation_sessions_global_code_unique
  on public.evaluation_sessions(pg_catalog.lower(pg_catalog.btrim(code)))
  where institution_id is null;
create unique index evaluation_sessions_institution_code_unique
  on public.evaluation_sessions(institution_id, pg_catalog.lower(pg_catalog.btrim(code)))
  where institution_id is not null;
create index evaluation_sessions_by_institution_status
  on public.evaluation_sessions(institution_id, status, label);

alter table public.evaluation_types enable row level security;
alter table public.evaluation_sessions enable row level security;

revoke all on public.evaluation_types, public.evaluation_sessions
  from public, anon, authenticated, service_role;
grant select, insert on public.evaluation_types, public.evaluation_sessions to authenticated;
grant update (code, label, status)
  on public.evaluation_types, public.evaluation_sessions
  to authenticated;
-- No DELETE grant. Administrators may correct codes and labels;
-- retire catalogue entries with status instead of deleting them.

create policy evaluation_types_read_global_or_affiliated on public.evaluation_types
  for select to authenticated
  using (
    institution_id is null
    or exists (
      select 1 from public.user_institutions ui
      where ui.user_id = (select auth.uid())
        and ui.institution_id = evaluation_types.institution_id
    )
    or (select private.has_role('system_admin'))
    or (select private.has_role('super_admin'))
  );
create policy evaluation_types_admin_insert on public.evaluation_types
  for insert to authenticated
  with check (
    created_by = (select auth.uid())
    and ((select private.has_role('system_admin')) or (select private.has_role('super_admin')))
  );
create policy evaluation_types_admin_update_status on public.evaluation_types
  for update to authenticated
  using ((select private.has_role('system_admin')) or (select private.has_role('super_admin')))
  with check ((select private.has_role('system_admin')) or (select private.has_role('super_admin')));

create policy evaluation_sessions_read_global_or_affiliated on public.evaluation_sessions
  for select to authenticated
  using (
    institution_id is null
    or exists (
      select 1 from public.user_institutions ui
      where ui.user_id = (select auth.uid())
        and ui.institution_id = evaluation_sessions.institution_id
    )
    or (select private.has_role('system_admin'))
    or (select private.has_role('super_admin'))
  );
create policy evaluation_sessions_admin_insert on public.evaluation_sessions
  for insert to authenticated
  with check (
    created_by = (select auth.uid())
    and ((select private.has_role('system_admin')) or (select private.has_role('super_admin')))
  );
create policy evaluation_sessions_admin_update_status on public.evaluation_sessions
  for update to authenticated
  using ((select private.has_role('system_admin')) or (select private.has_role('super_admin')))
  with check ((select private.has_role('system_admin')) or (select private.has_role('super_admin')));

-- Selector views exclude inactive values; base tables retain them for historical reads.
create view public.active_evaluation_types with (security_invoker = true) as
  select id, institution_id, code, label, status, created_by, created_at
  from public.evaluation_types
  where status = 'active';
create view public.active_evaluation_sessions with (security_invoker = true) as
  select id, institution_id, code, label, status, created_by, created_at
  from public.evaluation_sessions
  where status = 'active';
revoke all on public.active_evaluation_types, public.active_evaluation_sessions
  from public, anon, authenticated, service_role;
grant select on public.active_evaluation_types, public.active_evaluation_sessions to authenticated;

comment on table public.evaluation_types is
  'Independent extensible evaluation-type catalogue; null institution_id means globally available.';
comment on table public.evaluation_sessions is
  'Independent extensible evaluation-session catalogue; null institution_id means globally available.';
comment on view public.active_evaluation_types is
  'Authenticated selector view; excludes inactive items while the base table retains historical rows.';
comment on view public.active_evaluation_sessions is
  'Authenticated selector view; excludes inactive items while the base table retains historical rows.';

commit;
