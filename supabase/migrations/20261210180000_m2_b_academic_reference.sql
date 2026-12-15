-- M2-B: academic reference catalogue.
-- Depends on M1 and M2-A.1. Catalogue proposal workflows remain institution-only
-- until typed academic proposal details and their history contract are approved.
begin;

create table public.academic_units (
  id uuid primary key default gen_random_uuid(),
  institution_id uuid not null references public.institutions(id) on delete restrict,
  parent_unit_id uuid,
  unit_type text not null,
  name text not null,
  code text,
  status text not null default 'active',
  created_at timestamptz not null default pg_catalog.now(),
  updated_at timestamptz not null default pg_catalog.now(),
  constraint academic_units_type_nonblank check (pg_catalog.btrim(unit_type) <> ''),
  constraint academic_units_name_nonblank check (pg_catalog.btrim(name) <> ''),
  constraint academic_units_code_nonblank check (code is null or pg_catalog.btrim(code) <> ''),
  constraint academic_units_status_check check (status in ('active', 'inactive')),
  constraint academic_units_not_own_parent check (parent_unit_id is null or parent_unit_id <> id),
  constraint academic_units_id_institution_key unique (id, institution_id),
  constraint academic_units_parent_same_institution_fk
    foreign key (parent_unit_id, institution_id)
    references public.academic_units(id, institution_id) on delete restrict
);
create index academic_units_institution_status_idx on public.academic_units(institution_id, status, name);
create index academic_units_parent_idx on public.academic_units(parent_unit_id) where parent_unit_id is not null;
create unique index academic_units_active_code_unique
  on public.academic_units(institution_id, pg_catalog.lower(pg_catalog.btrim(code)))
  where code is not null and status = 'active';

create table public.programs (
  id uuid primary key default gen_random_uuid(),
  institution_id uuid not null references public.institutions(id) on delete restrict,
  name text not null,
  code text,
  status text not null default 'active',
  created_at timestamptz not null default pg_catalog.now(),
  updated_at timestamptz not null default pg_catalog.now(),
  constraint programs_name_nonblank check (pg_catalog.btrim(name) <> ''),
  constraint programs_code_nonblank check (code is null or pg_catalog.btrim(code) <> ''),
  constraint programs_status_check check (status in ('active', 'inactive')),
  constraint programs_id_institution_key unique (id, institution_id)
);
create index programs_institution_status_idx on public.programs(institution_id, status, name);
create unique index programs_institution_code_unique
  on public.programs(institution_id, pg_catalog.lower(pg_catalog.btrim(code))) where code is not null;

create table public.academic_levels (
  code text primary key,
  label text not null,
  sort_order integer not null,
  status text not null default 'active',
  created_at timestamptz not null default pg_catalog.now(),
  updated_at timestamptz not null default pg_catalog.now(),
  constraint academic_levels_code_nonblank check (pg_catalog.btrim(code) <> ''),
  constraint academic_levels_label_nonblank check (pg_catalog.btrim(label) <> ''),
  constraint academic_levels_sort_order_nonnegative check (sort_order >= 0),
  constraint academic_levels_status_check check (status in ('active', 'inactive'))
);
create index academic_levels_status_order_idx on public.academic_levels(status, sort_order, code);

create table public.program_levels (
  id uuid primary key default gen_random_uuid(),
  program_id uuid not null,
  institution_id uuid not null,
  level_code text not null references public.academic_levels(code) on delete restrict,
  created_at timestamptz not null default pg_catalog.now(),
  constraint program_levels_program_institution_fk foreign key (program_id, institution_id)
    references public.programs(id, institution_id) on delete restrict,
  constraint program_levels_program_level_unique unique(program_id, level_code),
  constraint program_levels_id_institution_key unique(id, institution_id)
);
create index program_levels_by_institution_idx on public.program_levels(institution_id, program_id);
create index program_levels_by_level_idx on public.program_levels(level_code, program_id);

create table public.program_academic_units (
  program_id uuid not null,
  academic_unit_id uuid not null,
  institution_id uuid not null,
  valid_from date not null default current_date,
  valid_to date,
  created_at timestamptz not null default pg_catalog.now(),
  constraint program_academic_units_program_fk foreign key (program_id, institution_id)
    references public.programs(id, institution_id) on delete restrict,
  constraint program_academic_units_unit_fk foreign key (academic_unit_id, institution_id)
    references public.academic_units(id, institution_id) on delete restrict,
  constraint program_academic_units_period_check check (valid_to is null or valid_to > valid_from),
  constraint program_academic_units_history_key primary key(program_id, academic_unit_id, valid_from)
);
create index program_academic_units_by_unit_idx
  on public.program_academic_units(academic_unit_id, valid_from desc, program_id);
create index program_academic_units_by_program_idx
  on public.program_academic_units(program_id, valid_from desc, academic_unit_id);
create unique index program_academic_units_one_open_link
  on public.program_academic_units(program_id, academic_unit_id) where valid_to is null;

create table public.courses (
  id uuid primary key default gen_random_uuid(),
  institution_id uuid not null references public.institutions(id) on delete restrict,
  code text not null,
  title text not null,
  description text,
  status text not null default 'active',
  created_at timestamptz not null default pg_catalog.now(),
  updated_at timestamptz not null default pg_catalog.now(),
  constraint courses_code_nonblank check (pg_catalog.btrim(code) <> ''),
  constraint courses_title_nonblank check (pg_catalog.btrim(title) <> ''),
  constraint courses_description_nonblank check (description is null or pg_catalog.btrim(description) <> ''),
  constraint courses_status_check check (status in ('active', 'inactive')),
  constraint courses_id_institution_key unique(id, institution_id),
  constraint courses_institution_code_unique unique(institution_id, code)
);
create index courses_institution_status_idx on public.courses(institution_id, status, title);

create table public.academic_years (
  id uuid primary key default gen_random_uuid(),
  institution_id uuid not null references public.institutions(id) on delete restrict,
  label text not null,
  starts_on date not null,
  ends_on date not null,
  status text not null default 'active',
  created_at timestamptz not null default pg_catalog.now(),
  updated_at timestamptz not null default pg_catalog.now(),
  constraint academic_years_label_nonblank check (pg_catalog.btrim(label) <> ''),
  constraint academic_years_dates_check check (ends_on > starts_on),
  constraint academic_years_status_check check (status in ('active', 'inactive')),
  constraint academic_years_label_unique unique(institution_id, label),
  constraint academic_years_id_institution_key unique(id, institution_id)
);
create index academic_years_institution_dates_idx on public.academic_years(institution_id, starts_on, ends_on);

create table public.academic_periods (
  id uuid primary key default gen_random_uuid(),
  academic_year_id uuid not null references public.academic_years(id) on delete restrict,
  code text not null,
  label text not null,
  position integer not null,
  starts_on date not null,
  ends_on date not null,
  status text not null default 'active',
  created_at timestamptz not null default pg_catalog.now(),
  updated_at timestamptz not null default pg_catalog.now(),
  constraint academic_periods_code_nonblank check (pg_catalog.btrim(code) <> ''),
  constraint academic_periods_label_nonblank check (pg_catalog.btrim(label) <> ''),
  constraint academic_periods_position_positive check (position > 0),
  constraint academic_periods_dates_check check (ends_on > starts_on),
  constraint academic_periods_status_check check (status in ('active', 'inactive')),
  constraint academic_periods_year_code_unique unique(academic_year_id, code),
  constraint academic_periods_year_position_unique unique(academic_year_id, position),
  constraint academic_periods_id_year_key unique(id, academic_year_id)
);
create index academic_periods_by_year_position_idx on public.academic_periods(academic_year_id, position);

create table public.course_offerings (
  id uuid primary key default gen_random_uuid(),
  institution_id uuid not null,
  course_id uuid not null,
  program_level_id uuid not null,
  academic_year_id uuid not null,
  status text not null default 'active',
  created_at timestamptz not null default pg_catalog.now(),
  updated_at timestamptz not null default pg_catalog.now(),
  constraint course_offerings_course_institution_fk foreign key(course_id, institution_id)
    references public.courses(id, institution_id) on delete restrict,
  constraint course_offerings_level_institution_fk foreign key(program_level_id, institution_id)
    references public.program_levels(id, institution_id) on delete restrict,
  constraint course_offerings_year_institution_fk foreign key(academic_year_id, institution_id)
    references public.academic_years(id, institution_id) on delete restrict,
  constraint course_offerings_status_check check (status in ('active', 'inactive')),
  constraint course_offerings_course_level_year_unique unique(course_id, program_level_id, academic_year_id),
  constraint course_offerings_id_institution_year_key unique(id, institution_id, academic_year_id)
);
create index course_offerings_year_status_idx on public.course_offerings(academic_year_id, status, course_id);
create index course_offerings_level_idx on public.course_offerings(program_level_id, academic_year_id);

-- Serialize unit hierarchy mutations so concurrent parent changes cannot create a cycle.
create or replace function private.prevent_academic_unit_cycle()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  v_cycle boolean;
begin
  perform pg_catalog.pg_advisory_xact_lock(741902, 1);
  if new.parent_unit_id is null then return new; end if;
  with recursive ancestors(unit_id, parent_unit_id) as (
    select u.id, u.parent_unit_id from public.academic_units u where u.id = new.parent_unit_id
    union all
    select u.id, u.parent_unit_id from public.academic_units u
      join ancestors a on u.id = a.parent_unit_id
  )
  select exists(select 1 from ancestors where unit_id = new.id) into v_cycle;
  if v_cycle then
    raise exception using errcode = '23514', message = 'Academic unit hierarchy cannot contain a cycle';
  end if;
  return new;
end;
$$;
revoke all on function private.prevent_academic_unit_cycle() from public, anon, authenticated, service_role;
create trigger academic_units_prevent_cycle before insert or update of parent_unit_id, institution_id
  on public.academic_units for each row execute function private.prevent_academic_unit_cycle();

create or replace function private.validate_academic_period_dates()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  v_starts date;
  v_ends date;
begin
  select y.starts_on, y.ends_on into v_starts, v_ends
    from public.academic_years y where y.id = new.academic_year_id;
  if not found or new.starts_on < v_starts or new.ends_on > v_ends then
    raise exception using errcode = '23514', message = 'Academic period dates must fall within the academic year';
  end if;
  return new;
end;
$$;
revoke all on function private.validate_academic_period_dates() from public, anon, authenticated, service_role;
create trigger academic_periods_validate_dates before insert or update of academic_year_id, starts_on, ends_on
  on public.academic_periods for each row execute function private.validate_academic_period_dates();

create or replace function private.set_academic_updated_at()
returns trigger language plpgsql set search_path = '' as $$
begin
  new.updated_at := pg_catalog.now();
  return new;
end;
$$;
revoke all on function private.set_academic_updated_at() from public, anon, authenticated, service_role;
create trigger academic_units_set_updated_at before update on public.academic_units
  for each row execute function private.set_academic_updated_at();
create trigger programs_set_updated_at before update on public.programs
  for each row execute function private.set_academic_updated_at();
create trigger academic_levels_set_updated_at before update on public.academic_levels
  for each row execute function private.set_academic_updated_at();
create trigger courses_set_updated_at before update on public.courses
  for each row execute function private.set_academic_updated_at();
create trigger academic_years_set_updated_at before update on public.academic_years
  for each row execute function private.set_academic_updated_at();
create trigger academic_periods_set_updated_at before update on public.academic_periods
  for each row execute function private.set_academic_updated_at();
create trigger course_offerings_set_updated_at before update on public.course_offerings
  for each row execute function private.set_academic_updated_at();

alter table public.academic_units enable row level security;
alter table public.programs enable row level security;
alter table public.academic_levels enable row level security;
alter table public.program_levels enable row level security;
alter table public.program_academic_units enable row level security;
alter table public.courses enable row level security;
alter table public.academic_years enable row level security;
alter table public.academic_periods enable row level security;
alter table public.course_offerings enable row level security;

revoke all on public.academic_units, public.programs, public.academic_levels, public.program_levels,
  public.program_academic_units, public.courses, public.academic_years, public.academic_periods,
  public.course_offerings from public, anon, authenticated, service_role;
grant select, insert on public.academic_units, public.programs, public.academic_levels,
  public.program_levels, public.program_academic_units, public.courses, public.academic_years,
  public.academic_periods, public.course_offerings to authenticated;
grant update (status) on public.academic_units, public.programs, public.courses,
  public.academic_years, public.academic_periods, public.course_offerings to authenticated;
grant update (parent_unit_id) on public.academic_units to authenticated;
grant update (label, sort_order, status) on public.academic_levels to authenticated;
grant update (valid_to) on public.program_academic_units to authenticated;
-- No direct DELETE privilege: referenced catalogue history is deactivated or closed instead.

create policy academic_units_read_catalog on public.academic_units for select to authenticated
  using (exists (select 1 from public.user_institutions ui
    where ui.user_id = (select auth.uid()) and ui.institution_id = academic_units.institution_id)
    or (select private.has_role('system_admin')) or (select private.has_role('super_admin')));
create policy academic_units_admin_write on public.academic_units for all to authenticated
  using ((select private.has_role('system_admin')) or (select private.has_role('super_admin')))
  with check ((select private.has_role('system_admin')) or (select private.has_role('super_admin')));

create policy programs_read_catalog on public.programs for select to authenticated
  using (exists (select 1 from public.user_institutions ui
    where ui.user_id = (select auth.uid()) and ui.institution_id = programs.institution_id)
    or (select private.has_role('system_admin')) or (select private.has_role('super_admin')));
create policy programs_admin_write on public.programs for all to authenticated
  using ((select private.has_role('system_admin')) or (select private.has_role('super_admin')))
  with check ((select private.has_role('system_admin')) or (select private.has_role('super_admin')));

create policy academic_levels_read_authenticated on public.academic_levels for select to authenticated using (true);
create policy academic_levels_admin_write on public.academic_levels for all to authenticated
  using ((select private.has_role('system_admin')) or (select private.has_role('super_admin')))
  with check ((select private.has_role('system_admin')) or (select private.has_role('super_admin')));

create policy program_levels_read_catalog on public.program_levels for select to authenticated
  using (exists (select 1 from public.user_institutions ui
    where ui.user_id = (select auth.uid()) and ui.institution_id = program_levels.institution_id)
    or (select private.has_role('system_admin')) or (select private.has_role('super_admin')));
create policy program_levels_admin_write on public.program_levels for all to authenticated
  using ((select private.has_role('system_admin')) or (select private.has_role('super_admin')))
  with check ((select private.has_role('system_admin')) or (select private.has_role('super_admin')));

create policy program_academic_units_read_catalog on public.program_academic_units for select to authenticated
  using (exists (select 1 from public.user_institutions ui
    where ui.user_id = (select auth.uid()) and ui.institution_id = program_academic_units.institution_id)
    or (select private.has_role('system_admin')) or (select private.has_role('super_admin')));
create policy program_academic_units_admin_write on public.program_academic_units for all to authenticated
  using ((select private.has_role('system_admin')) or (select private.has_role('super_admin')))
  with check ((select private.has_role('system_admin')) or (select private.has_role('super_admin')));

create policy courses_read_catalog on public.courses for select to authenticated
  using (exists (select 1 from public.user_institutions ui
    where ui.user_id = (select auth.uid()) and ui.institution_id = courses.institution_id)
    or (select private.has_role('system_admin')) or (select private.has_role('super_admin')));
create policy courses_admin_write on public.courses for all to authenticated
  using ((select private.has_role('system_admin')) or (select private.has_role('super_admin')))
  with check ((select private.has_role('system_admin')) or (select private.has_role('super_admin')));

create policy academic_years_read_catalog on public.academic_years for select to authenticated
  using (exists (select 1 from public.user_institutions ui
    where ui.user_id = (select auth.uid()) and ui.institution_id = academic_years.institution_id)
    or (select private.has_role('system_admin')) or (select private.has_role('super_admin')));
create policy academic_years_admin_write on public.academic_years for all to authenticated
  using ((select private.has_role('system_admin')) or (select private.has_role('super_admin')))
  with check ((select private.has_role('system_admin')) or (select private.has_role('super_admin')));

create policy academic_periods_read_catalog on public.academic_periods for select to authenticated
  using (exists (select 1 from public.academic_years y join public.user_institutions ui
      on ui.institution_id = y.institution_id
    where y.id = academic_periods.academic_year_id and ui.user_id = (select auth.uid()))
    or (select private.has_role('system_admin')) or (select private.has_role('super_admin')));
create policy academic_periods_admin_write on public.academic_periods for all to authenticated
  using ((select private.has_role('system_admin')) or (select private.has_role('super_admin')))
  with check ((select private.has_role('system_admin')) or (select private.has_role('super_admin')));

create policy course_offerings_read_catalog on public.course_offerings for select to authenticated
  using (exists (select 1 from public.user_institutions ui
    where ui.user_id = (select auth.uid()) and ui.institution_id = course_offerings.institution_id)
    or (select private.has_role('system_admin')) or (select private.has_role('super_admin')));
create policy course_offerings_admin_write on public.course_offerings for all to authenticated
  using ((select private.has_role('system_admin')) or (select private.has_role('super_admin')))
  with check ((select private.has_role('system_admin')) or (select private.has_role('super_admin')));

comment on table public.academic_units is 'Extensible institution-scoped academic-unit tree; parent may be null and types are open text values.';
comment on table public.programs is 'Institution-scoped programmes; no primary academic unit is required.';
comment on table public.program_academic_units is 'Historical many-to-many programme/unit associations; close with valid_to instead of deleting.';
comment on table public.academic_levels is 'Global extensible academic-level reference; no seed codes are imposed.';
comment on table public.courses is 'Institution-scoped UE/matiere catalogue; one row represents either interface label.';
comment on table public.course_offerings is 'Historical teaching offer joining a course, program level and academic year within one institution.';

commit;
