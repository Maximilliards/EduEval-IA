-- M2-A.2: typed proposals for M2-B/M2-C catalogues; M2-A.1 institution flow is retained.
begin;

alter table public.catalog_proposals
  drop constraint catalog_proposals_kind_m2a1_check,
  add column justification text,
  add column possible_duplicate boolean not null default false,
  add constraint catalog_proposals_kind_m2a2_check
    check (proposal_kind in ('institution','academic_unit','program','course','evaluation_type','evaluation_session')),
  add constraint catalog_proposals_academic_context_check
    check (proposal_kind='institution' or institution_context_id is not null),
  add constraint catalog_proposals_id_kind_context_unique
    unique (id, proposal_kind, institution_context_id);

-- Required composite target keys let the result enforce institution equality in PostgreSQL.
alter table public.evaluation_types
  add constraint evaluation_types_id_institution_key unique(id, institution_id);
alter table public.evaluation_sessions
  add constraint evaluation_sessions_id_institution_key unique(id, institution_id);

alter table public.catalog_proposal_results
  drop constraint catalog_proposal_results_kind_check,
  add column academic_unit_id uuid,
  add column program_id uuid,
  add column course_id uuid,
  add column evaluation_type_id uuid,
  add column evaluation_session_id uuid,
  add constraint catalog_proposal_results_kind_check check (
    (proposal_kind = 'institution' and institution_id is not null
      and academic_unit_id is null and program_id is null and course_id is null
      and evaluation_type_id is null and evaluation_session_id is null)
    or (proposal_kind = 'academic_unit' and institution_id is not null
      and academic_unit_id is not null and program_id is null and course_id is null
      and evaluation_type_id is null and evaluation_session_id is null)
    or (proposal_kind = 'program' and institution_id is not null
      and academic_unit_id is null and program_id is not null and course_id is null
      and evaluation_type_id is null and evaluation_session_id is null)
    or (proposal_kind = 'course' and institution_id is not null
      and academic_unit_id is null and program_id is null and course_id is not null
      and evaluation_type_id is null and evaluation_session_id is null)
    or (proposal_kind = 'evaluation_type' and institution_id is not null
      and academic_unit_id is null and program_id is null and course_id is null
      and evaluation_type_id is not null and evaluation_session_id is null)
    or (proposal_kind = 'evaluation_session' and institution_id is not null
      and academic_unit_id is null and program_id is null and course_id is null
      and evaluation_type_id is null and evaluation_session_id is not null)
  ),
  add constraint catalog_proposal_results_unit_institution_fk
    foreign key (academic_unit_id, institution_id)
    references public.academic_units(id, institution_id) on delete restrict,
  add constraint catalog_proposal_results_program_institution_fk
    foreign key (program_id, institution_id)
    references public.programs(id, institution_id) on delete restrict,
  add constraint catalog_proposal_results_course_institution_fk
    foreign key (course_id, institution_id)
    references public.courses(id, institution_id) on delete restrict,
  add constraint catalog_proposal_results_evaluation_type_institution_fk
    foreign key (evaluation_type_id, institution_id)
    references public.evaluation_types(id, institution_id) on delete restrict,
  add constraint catalog_proposal_results_evaluation_session_institution_fk
    foreign key (evaluation_session_id, institution_id)
    references public.evaluation_sessions(id, institution_id) on delete restrict;
create index catalog_proposal_results_by_unit on public.catalog_proposal_results(academic_unit_id) where academic_unit_id is not null;
create index catalog_proposal_results_by_program on public.catalog_proposal_results(program_id) where program_id is not null;
create index catalog_proposal_results_by_course on public.catalog_proposal_results(course_id) where course_id is not null;
create index catalog_proposal_results_by_evaluation_type on public.catalog_proposal_results(evaluation_type_id) where evaluation_type_id is not null;
create index catalog_proposal_results_by_evaluation_session on public.catalog_proposal_results(evaluation_session_id) where evaluation_session_id is not null;

create table public.academic_unit_proposal_details (
  proposal_id uuid primary key,
  proposal_kind text not null default 'academic_unit',
  institution_id uuid not null,
  proposed_parent_unit_id uuid,
  proposed_unit_type text not null,
  proposed_name text not null,
  proposed_code text,
  proposed_description text,
  created_at timestamptz not null default pg_catalog.now(),
  constraint academic_unit_proposal_details_kind_check check (proposal_kind='academic_unit'),
  constraint academic_unit_proposal_details_type_nonblank check (pg_catalog.btrim(proposed_unit_type)<>''),
  constraint academic_unit_proposal_details_name_nonblank check (pg_catalog.btrim(proposed_name)<>''),
  constraint academic_unit_proposal_details_code_nonblank check (proposed_code is null or pg_catalog.btrim(proposed_code)<>''),
  constraint academic_unit_proposal_details_description_nonblank check (proposed_description is null or pg_catalog.btrim(proposed_description)<>''),
  constraint academic_unit_proposal_details_parent_context_fk
    foreign key (proposal_id,proposal_kind,institution_id)
    references public.catalog_proposals(id,proposal_kind,institution_context_id) on delete restrict,
  constraint academic_unit_proposal_details_institution_fk
    foreign key (institution_id) references public.institutions(id) on delete restrict,
  constraint academic_unit_proposal_details_parent_unit_fk
    foreign key (proposed_parent_unit_id,institution_id)
    references public.academic_units(id,institution_id) on delete restrict,
  constraint academic_unit_proposal_details_proposal_kind_unique unique(proposal_id,proposal_kind,institution_id)
);

create table public.program_proposal_details (
  proposal_id uuid primary key,
  proposal_kind text not null default 'program',
  institution_id uuid not null,
  proposed_name text not null,
  proposed_code text,
  proposed_description text,
  created_at timestamptz not null default pg_catalog.now(),
  constraint program_proposal_details_kind_check check (proposal_kind='program'),
  constraint program_proposal_details_name_nonblank check (pg_catalog.btrim(proposed_name)<>''),
  constraint program_proposal_details_code_nonblank check (proposed_code is null or pg_catalog.btrim(proposed_code)<>''),
  constraint program_proposal_details_description_nonblank check (proposed_description is null or pg_catalog.btrim(proposed_description)<>''),
  constraint program_proposal_details_parent_context_fk
    foreign key (proposal_id,proposal_kind,institution_id)
    references public.catalog_proposals(id,proposal_kind,institution_context_id) on delete restrict,
  constraint program_proposal_details_institution_fk
    foreign key (institution_id) references public.institutions(id) on delete restrict,
  constraint program_proposal_details_proposal_kind_unique unique(proposal_id,proposal_kind,institution_id)
);

create table public.program_proposal_academic_units (
  proposal_id uuid not null,
  proposal_kind text not null default 'program',
  institution_id uuid not null,
  academic_unit_id uuid not null,
  created_at timestamptz not null default pg_catalog.now(),
  constraint program_proposal_academic_units_kind_check check (proposal_kind='program'),
  constraint program_proposal_academic_units_pk primary key(proposal_id,academic_unit_id),
  constraint program_proposal_academic_units_detail_fk
    foreign key(proposal_id,proposal_kind,institution_id)
    references public.program_proposal_details(proposal_id,proposal_kind,institution_id) on delete restrict,
  constraint program_proposal_academic_units_unit_fk
    foreign key(academic_unit_id,institution_id)
    references public.academic_units(id,institution_id) on delete restrict
);
create index program_proposal_academic_units_by_unit on public.program_proposal_academic_units(academic_unit_id,institution_id);
create index academic_unit_proposal_details_by_parent on public.academic_unit_proposal_details(proposed_parent_unit_id,institution_id)
  where proposed_parent_unit_id is not null;

create table public.course_proposal_details (
  proposal_id uuid primary key,
  proposal_kind text not null default 'course',
  institution_id uuid not null,
  proposed_title text not null,
  proposed_code text,
  proposed_description text,
  proposed_program_level_id uuid,
  proposed_academic_year_id uuid,
  created_at timestamptz not null default pg_catalog.now(),
  constraint course_proposal_details_kind_check check (proposal_kind='course'),
  constraint course_proposal_details_title_nonblank check (pg_catalog.btrim(proposed_title)<>''),
  constraint course_proposal_details_code_nonblank check (proposed_code is null or pg_catalog.btrim(proposed_code)<>''),
  constraint course_proposal_details_description_nonblank check (proposed_description is null or pg_catalog.btrim(proposed_description)<>''),
  constraint course_proposal_details_offering_pair_check check ((proposed_program_level_id is null)=(proposed_academic_year_id is null)),
  constraint course_proposal_details_parent_context_fk
    foreign key(proposal_id,proposal_kind,institution_id)
    references public.catalog_proposals(id,proposal_kind,institution_context_id) on delete restrict,
  constraint course_proposal_details_institution_fk foreign key(institution_id)
    references public.institutions(id) on delete restrict,
  constraint course_proposal_details_program_level_fk foreign key(proposed_program_level_id,institution_id)
    references public.program_levels(id,institution_id) on delete restrict,
  constraint course_proposal_details_year_fk foreign key(proposed_academic_year_id,institution_id)
    references public.academic_years(id,institution_id) on delete restrict,
  constraint course_proposal_details_proposal_kind_unique unique(proposal_id,proposal_kind,institution_id)
);
create index course_proposal_details_by_program_level on public.course_proposal_details(proposed_program_level_id,institution_id)
  where proposed_program_level_id is not null;
create index course_proposal_details_by_year on public.course_proposal_details(proposed_academic_year_id,institution_id)
  where proposed_academic_year_id is not null;

create table public.evaluation_type_proposal_details (
  proposal_id uuid primary key,
  proposal_kind text not null default 'evaluation_type',
  institution_id uuid not null,
  proposed_code text,
  proposed_label text not null,
  proposed_description text,
  created_at timestamptz not null default pg_catalog.now(),
  constraint evaluation_type_proposal_details_kind_check check(proposal_kind='evaluation_type'),
  constraint evaluation_type_proposal_details_label_nonblank check(pg_catalog.btrim(proposed_label)<>''),
  constraint evaluation_type_proposal_details_code_nonblank check(proposed_code is null or pg_catalog.btrim(proposed_code)<>''),
  constraint evaluation_type_proposal_details_description_nonblank check(proposed_description is null or pg_catalog.btrim(proposed_description)<>''),
  constraint evaluation_type_proposal_details_parent_context_fk
    foreign key(proposal_id,proposal_kind,institution_id)
    references public.catalog_proposals(id,proposal_kind,institution_context_id) on delete restrict,
  constraint evaluation_type_proposal_details_institution_fk foreign key(institution_id)
    references public.institutions(id) on delete restrict,
  constraint evaluation_type_proposal_details_proposal_kind_unique unique(proposal_id,proposal_kind,institution_id)
);

create table public.evaluation_session_proposal_details (
  proposal_id uuid primary key,
  proposal_kind text not null default 'evaluation_session',
  institution_id uuid not null,
  proposed_code text,
  proposed_label text not null,
  proposed_description text,
  created_at timestamptz not null default pg_catalog.now(),
  constraint evaluation_session_proposal_details_kind_check check(proposal_kind='evaluation_session'),
  constraint evaluation_session_proposal_details_label_nonblank check(pg_catalog.btrim(proposed_label)<>''),
  constraint evaluation_session_proposal_details_code_nonblank check(proposed_code is null or pg_catalog.btrim(proposed_code)<>''),
  constraint evaluation_session_proposal_details_description_nonblank check(proposed_description is null or pg_catalog.btrim(proposed_description)<>''),
  constraint evaluation_session_proposal_details_parent_context_fk
    foreign key(proposal_id,proposal_kind,institution_id)
    references public.catalog_proposals(id,proposal_kind,institution_context_id) on delete restrict,
  constraint evaluation_session_proposal_details_institution_fk foreign key(institution_id)
    references public.institutions(id) on delete restrict,
  constraint evaluation_session_proposal_details_proposal_kind_unique unique(proposal_id,proposal_kind,institution_id)
);

alter table public.academic_unit_proposal_details enable row level security;
alter table public.program_proposal_details enable row level security;
alter table public.program_proposal_academic_units enable row level security;
alter table public.course_proposal_details enable row level security;
alter table public.evaluation_type_proposal_details enable row level security;
alter table public.evaluation_session_proposal_details enable row level security;
revoke all on public.academic_unit_proposal_details,public.program_proposal_details,
  public.program_proposal_academic_units,public.course_proposal_details,
  public.evaluation_type_proposal_details,public.evaluation_session_proposal_details
  from public,anon,authenticated,service_role;
grant select on public.academic_unit_proposal_details,public.program_proposal_details,
  public.program_proposal_academic_units,public.course_proposal_details,
  public.evaluation_type_proposal_details,public.evaluation_session_proposal_details
  to authenticated;

create policy academic_unit_proposal_details_select_owner_reviewer on public.academic_unit_proposal_details
  for select to authenticated using(exists(select 1 from public.catalog_proposals p where p.id=proposal_id
    and (p.submitted_by=(select auth.uid()) or (select private.has_role('system_admin')) or (select private.has_role('super_admin')))));
create policy program_proposal_details_select_owner_reviewer on public.program_proposal_details
  for select to authenticated using(exists(select 1 from public.catalog_proposals p where p.id=proposal_id
    and (p.submitted_by=(select auth.uid()) or (select private.has_role('system_admin')) or (select private.has_role('super_admin')))));
create policy program_proposal_academic_units_select_owner_reviewer on public.program_proposal_academic_units
  for select to authenticated using(exists(select 1 from public.catalog_proposals p where p.id=proposal_id
    and (p.submitted_by=(select auth.uid()) or (select private.has_role('system_admin')) or (select private.has_role('super_admin')))));
create policy course_proposal_details_select_owner_reviewer on public.course_proposal_details
  for select to authenticated using(exists(select 1 from public.catalog_proposals p where p.id=proposal_id
    and (p.submitted_by=(select auth.uid()) or (select private.has_role('system_admin')) or (select private.has_role('super_admin')))));
create policy evaluation_type_proposal_details_select_owner_reviewer on public.evaluation_type_proposal_details
  for select to authenticated using(exists(select 1 from public.catalog_proposals p where p.id=proposal_id
    and (p.submitted_by=(select auth.uid()) or (select private.has_role('system_admin')) or (select private.has_role('super_admin')))));
create policy evaluation_session_proposal_details_select_owner_reviewer on public.evaluation_session_proposal_details
  for select to authenticated using(exists(select 1 from public.catalog_proposals p where p.id=proposal_id
    and (p.submitted_by=(select auth.uid()) or (select private.has_role('system_admin')) or (select private.has_role('super_admin')))));

create or replace function private.has_academic_catalog_duplicate(
  p_kind text,p_institution_id uuid,p_details jsonb
)
returns boolean language plpgsql stable security definer set search_path = '' as $$
begin
  if p_kind='academic_unit' then
    return exists(select 1 from public.academic_units x where x.institution_id=p_institution_id
      and (
        (nullif(pg_catalog.btrim(p_details->>'code'),'') is not null and pg_catalog.lower(pg_catalog.btrim(x.code))=pg_catalog.lower(pg_catalog.btrim(p_details->>'code')))
        or (pg_catalog.lower(pg_catalog.btrim(x.name))=pg_catalog.lower(pg_catalog.btrim(p_details->>'name'))
          and pg_catalog.lower(pg_catalog.btrim(x.unit_type))=pg_catalog.lower(pg_catalog.btrim(p_details->>'unit_type'))
          and x.parent_unit_id is not distinct from nullif(p_details->>'parent_unit_id','')::uuid)
      ));
  elsif p_kind='program' then
    return exists(select 1 from public.programs x where x.institution_id=p_institution_id
      and (
        (nullif(pg_catalog.btrim(p_details->>'code'),'') is not null and pg_catalog.lower(pg_catalog.btrim(x.code))=pg_catalog.lower(pg_catalog.btrim(p_details->>'code')))
        or pg_catalog.lower(pg_catalog.btrim(x.name))=pg_catalog.lower(pg_catalog.btrim(p_details->>'name'))
      ));
  elsif p_kind='course' then
    return exists(select 1 from public.courses x where x.institution_id=p_institution_id
      and (
        (nullif(pg_catalog.btrim(p_details->>'code'),'') is not null and pg_catalog.lower(pg_catalog.btrim(x.code))=pg_catalog.lower(pg_catalog.btrim(p_details->>'code')))
        or pg_catalog.lower(pg_catalog.btrim(x.title))=pg_catalog.lower(pg_catalog.btrim(p_details->>'title'))
      ));
  elsif p_kind='evaluation_type' then
    return exists(select 1 from public.evaluation_types x where x.institution_id=p_institution_id
      and (
        (nullif(pg_catalog.btrim(p_details->>'code'),'') is not null and pg_catalog.lower(pg_catalog.btrim(x.code))=pg_catalog.lower(pg_catalog.btrim(p_details->>'code')))
        or pg_catalog.lower(pg_catalog.btrim(x.label))=pg_catalog.lower(pg_catalog.btrim(p_details->>'label'))
      ));
  elsif p_kind='evaluation_session' then
    return exists(select 1 from public.evaluation_sessions x where x.institution_id=p_institution_id
      and (
        (nullif(pg_catalog.btrim(p_details->>'code'),'') is not null and pg_catalog.lower(pg_catalog.btrim(x.code))=pg_catalog.lower(pg_catalog.btrim(p_details->>'code')))
        or pg_catalog.lower(pg_catalog.btrim(x.label))=pg_catalog.lower(pg_catalog.btrim(p_details->>'label'))
      ));
  end if;
  return false;
end;
$$;
revoke all on function private.has_academic_catalog_duplicate(text,uuid,jsonb) from public,anon,authenticated,service_role;

create or replace function private.create_academic_catalog_proposal(
  p_kind text,p_institution_id uuid,p_details jsonb,p_justification text
)
returns uuid language plpgsql security definer set search_path = '' as $$
declare
  v_actor uuid:=auth.uid();
  v_proposal_id uuid:=gen_random_uuid();
  v_duplicate boolean;
  v_unit_id uuid;
  v_unit_count integer;
  v_input_count integer;
  v_parent_id uuid;
  v_program_level_id uuid;
  v_academic_year_id uuid;
begin
  if v_actor is null then raise exception using errcode='42501',message='Authentication required'; end if;
  if not private.has_role('teacher') then raise exception using errcode='42501',message='Teacher role required'; end if;
  if p_kind not in ('academic_unit','program','course','evaluation_type','evaluation_session') then
    raise exception using errcode='22023',message='Unsupported academic catalogue proposal kind';
  end if;
  if p_institution_id is null or not exists(select 1 from public.user_institutions ui
      where ui.user_id=v_actor and ui.institution_id=p_institution_id) then
    raise exception using errcode='42501',message='Institution affiliation required';
  end if;
  if not exists(select 1 from public.institutions i where i.id=p_institution_id and i.status='active') then
    raise exception using errcode='23514',message='Institution is inactive or unavailable';
  end if;
  if nullif(pg_catalog.btrim(p_justification),'') is null then p_justification:=null; end if;

  if p_kind='academic_unit' then
    if nullif(pg_catalog.btrim(p_details->>'name'),'') is null or nullif(pg_catalog.btrim(p_details->>'unit_type'),'') is null then
      raise exception using errcode='22023',message='Academic unit name and type are required';
    end if;
    v_parent_id:=nullif(p_details->>'parent_unit_id','')::uuid;
    if v_parent_id is not null and not exists(select 1 from public.academic_units u where u.id=v_parent_id and u.institution_id=p_institution_id and u.status='active') then
      raise exception using errcode='23503',message='Academic unit parent must be active in the selected institution';
    end if;
  elsif p_kind='program' then
    if nullif(pg_catalog.btrim(p_details->>'name'),'') is null then raise exception using errcode='22023',message='Program name is required'; end if;
    select pg_catalog.count(*)::integer,pg_catalog.count(distinct x)::integer into v_input_count,v_unit_count
      from pg_catalog.jsonb_array_elements_text(coalesce(p_details->'academic_unit_ids','[]'::jsonb)) as a(x);
    if v_input_count<>v_unit_count then raise exception using errcode='22023',message='Duplicate academic unit in proposal'; end if;
    for v_unit_id in select x::uuid from pg_catalog.jsonb_array_elements_text(coalesce(p_details->'academic_unit_ids','[]'::jsonb)) as a(x) loop
      if not exists(select 1 from public.academic_units u where u.id=v_unit_id and u.institution_id=p_institution_id and u.status='active') then
        raise exception using errcode='23503',message='Program unit must be active in the selected institution';
      end if;
    end loop;
  elsif p_kind='course' then
    if nullif(pg_catalog.btrim(p_details->>'title'),'') is null then raise exception using errcode='22023',message='Course title is required'; end if;
    v_program_level_id:=nullif(p_details->>'program_level_id','')::uuid;
    v_academic_year_id:=nullif(p_details->>'academic_year_id','')::uuid;
    if (v_program_level_id is null)<>(v_academic_year_id is null) then
      raise exception using errcode='22023',message='Program level and academic year must be provided together';
    end if;
    if v_program_level_id is not null and not exists(
      select 1 from public.program_levels pl join public.programs p on p.id=pl.program_id and p.institution_id=pl.institution_id
      join public.academic_levels al on al.code=pl.level_code join public.academic_years y on y.institution_id=pl.institution_id
      where pl.id=v_program_level_id and pl.institution_id=p_institution_id and y.id=v_academic_year_id
        and p.status='active' and al.status='active' and y.status='active') then
      raise exception using errcode='23503',message='Course context must use an active program level and academic year from the selected institution';
    end if;
  elsif p_kind='evaluation_type' or p_kind='evaluation_session' then
    if nullif(pg_catalog.btrim(p_details->>'label'),'') is null then raise exception using errcode='22023',message='Catalogue label is required'; end if;
  end if;

  v_duplicate:=private.has_academic_catalog_duplicate(p_kind,p_institution_id,p_details);
  insert into public.catalog_proposals(id,submitted_by,proposal_kind,institution_context_id,justification,possible_duplicate)
    values(v_proposal_id,v_actor,p_kind,p_institution_id,p_justification,v_duplicate);

  if p_kind='academic_unit' then
    insert into public.academic_unit_proposal_details(proposal_id,institution_id,proposed_parent_unit_id,proposed_unit_type,proposed_name,proposed_code,proposed_description)
    values(v_proposal_id,p_institution_id,v_parent_id,pg_catalog.btrim(p_details->>'unit_type'),pg_catalog.btrim(p_details->>'name'),nullif(pg_catalog.btrim(p_details->>'code'),''),nullif(pg_catalog.btrim(p_details->>'description'),''));
  elsif p_kind='program' then
    insert into public.program_proposal_details(proposal_id,institution_id,proposed_name,proposed_code,proposed_description)
    values(v_proposal_id,p_institution_id,pg_catalog.btrim(p_details->>'name'),nullif(pg_catalog.btrim(p_details->>'code'),''),nullif(pg_catalog.btrim(p_details->>'description'),''));
    for v_unit_id in select x::uuid from pg_catalog.jsonb_array_elements_text(coalesce(p_details->'academic_unit_ids','[]'::jsonb)) as a(x) loop
      insert into public.program_proposal_academic_units(proposal_id,institution_id,academic_unit_id) values(v_proposal_id,p_institution_id,v_unit_id);
    end loop;
  elsif p_kind='course' then
    insert into public.course_proposal_details(proposal_id,institution_id,proposed_title,proposed_code,proposed_description,proposed_program_level_id,proposed_academic_year_id)
    values(v_proposal_id,p_institution_id,pg_catalog.btrim(p_details->>'title'),nullif(pg_catalog.btrim(p_details->>'code'),''),nullif(pg_catalog.btrim(p_details->>'description'),''),v_program_level_id,v_academic_year_id);
  elsif p_kind='evaluation_type' then
    insert into public.evaluation_type_proposal_details(proposal_id,institution_id,proposed_code,proposed_label,proposed_description)
    values(v_proposal_id,p_institution_id,nullif(pg_catalog.btrim(p_details->>'code'),''),pg_catalog.btrim(p_details->>'label'),nullif(pg_catalog.btrim(p_details->>'description'),''));
  else
    insert into public.evaluation_session_proposal_details(proposal_id,institution_id,proposed_code,proposed_label,proposed_description)
    values(v_proposal_id,p_institution_id,nullif(pg_catalog.btrim(p_details->>'code'),''),pg_catalog.btrim(p_details->>'label'),nullif(pg_catalog.btrim(p_details->>'description'),''));
  end if;
  insert into public.catalog_proposal_events(proposal_id,actor_user_id,action,from_status,to_status,reason)
    values(v_proposal_id,v_actor,'submitted',null,'pending',null);
  return v_proposal_id;
end;
$$;
revoke all on function private.create_academic_catalog_proposal(text,uuid,jsonb,text) from public,anon,authenticated,service_role;

create or replace function private.assert_catalog_proposal_integrity(p_proposal_id uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare
  v_kind text;
  v_status text;
  v_context_institution_id uuid;
  v_details integer;
  v_expected boolean;
begin
  select p.proposal_kind,p.status,p.institution_context_id into v_kind,v_status,v_context_institution_id
    from public.catalog_proposals p where p.id=p_proposal_id;
  if not found then return; end if;
  select
    (select count(*) from public.institution_proposal_details d where d.proposal_id=p_proposal_id)
    +(select count(*) from public.academic_unit_proposal_details d where d.proposal_id=p_proposal_id)
    +(select count(*) from public.program_proposal_details d where d.proposal_id=p_proposal_id)
    +(select count(*) from public.course_proposal_details d where d.proposal_id=p_proposal_id)
    +(select count(*) from public.evaluation_type_proposal_details d where d.proposal_id=p_proposal_id)
    +(select count(*) from public.evaluation_session_proposal_details d where d.proposal_id=p_proposal_id)
    into v_details;
  if v_details<>1 then raise exception using errcode='23514',message='Catalog proposal requires exactly one typed detail'; end if;
  v_expected:=case v_kind
    when 'institution' then exists(select 1 from public.institution_proposal_details where proposal_id=p_proposal_id)
    when 'academic_unit' then exists(select 1 from public.academic_unit_proposal_details where proposal_id=p_proposal_id)
    when 'program' then exists(select 1 from public.program_proposal_details where proposal_id=p_proposal_id)
    when 'course' then exists(select 1 from public.course_proposal_details where proposal_id=p_proposal_id)
    when 'evaluation_type' then exists(select 1 from public.evaluation_type_proposal_details where proposal_id=p_proposal_id)
    when 'evaluation_session' then exists(select 1 from public.evaluation_session_proposal_details where proposal_id=p_proposal_id)
    else false end;
  if not v_expected then raise exception using errcode='23514',message='Catalog proposal detail type does not match proposal kind'; end if;
  if v_status='approved' then
    if not exists(select 1 from public.catalog_proposal_results r where r.proposal_id=p_proposal_id and r.proposal_kind=v_kind) then
      raise exception using errcode='23514',message='Approved proposal requires its typed canonical result';
    end if;
    if v_kind<>'institution' and not exists(select 1 from public.catalog_proposal_results r
      where r.proposal_id=p_proposal_id and r.proposal_kind=v_kind and r.institution_id=v_context_institution_id) then
      raise exception using errcode='23514',message='Catalog proposal result must belong to its selected institution';
    end if;
  elsif exists(select 1 from public.catalog_proposal_results r where r.proposal_id=p_proposal_id) then
    raise exception using errcode='23514',message='Only an approved proposal may have a canonical result';
  end if;
end;
$$;
revoke all on function private.assert_catalog_proposal_integrity(uuid) from public,anon,authenticated,service_role;

create or replace function private.check_catalog_proposal_detail_integrity()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if tg_op='DELETE' then perform private.assert_catalog_proposal_integrity(old.proposal_id);
  else perform private.assert_catalog_proposal_integrity(new.proposal_id); end if;
  return null;
end;
$$;
revoke all on function private.check_catalog_proposal_detail_integrity() from public,anon,authenticated,service_role;
create constraint trigger institution_proposal_detail_integrity_check after insert or update or delete on public.institution_proposal_details
  deferrable initially deferred for each row execute function private.check_catalog_proposal_detail_integrity();
create constraint trigger academic_unit_proposal_detail_integrity_check after insert or update or delete on public.academic_unit_proposal_details
  deferrable initially deferred for each row execute function private.check_catalog_proposal_detail_integrity();
create constraint trigger program_proposal_detail_integrity_check after insert or update or delete on public.program_proposal_details
  deferrable initially deferred for each row execute function private.check_catalog_proposal_detail_integrity();
create constraint trigger course_proposal_detail_integrity_check after insert or update or delete on public.course_proposal_details
  deferrable initially deferred for each row execute function private.check_catalog_proposal_detail_integrity();
create constraint trigger evaluation_type_proposal_detail_integrity_check after insert or update or delete on public.evaluation_type_proposal_details
  deferrable initially deferred for each row execute function private.check_catalog_proposal_detail_integrity();
create constraint trigger evaluation_session_proposal_detail_integrity_check after insert or update or delete on public.evaluation_session_proposal_details
  deferrable initially deferred for each row execute function private.check_catalog_proposal_detail_integrity();

-- The existing proposal and result integrity triggers call the replaced typed assertion above.

create or replace function public.submit_academic_unit_proposal(
  p_institution_id uuid,p_name text,p_unit_type text,p_parent_unit_id uuid default null,
  p_code text default null,p_description text default null,p_justification text default null
)
returns uuid language plpgsql security definer set search_path = '' as $$
begin
  return private.create_academic_catalog_proposal('academic_unit',p_institution_id,
    pg_catalog.jsonb_build_object('name',p_name,'unit_type',p_unit_type,'parent_unit_id',p_parent_unit_id,'code',p_code,'description',p_description),p_justification);
end;
$$;
revoke all on function public.submit_academic_unit_proposal(uuid,text,text,uuid,text,text,text) from public,anon,service_role;
grant execute on function public.submit_academic_unit_proposal(uuid,text,text,uuid,text,text,text) to authenticated;

create or replace function public.submit_program_proposal(
  p_institution_id uuid,p_name text,p_code text default null,p_description text default null,
  p_academic_unit_ids uuid[] default '{}'::uuid[],p_justification text default null
)
returns uuid language plpgsql security definer set search_path = '' as $$
begin
  return private.create_academic_catalog_proposal('program',p_institution_id,
    pg_catalog.jsonb_build_object('name',p_name,'code',p_code,'description',p_description,'academic_unit_ids',pg_catalog.to_jsonb(coalesce(p_academic_unit_ids,'{}'::uuid[]))),p_justification);
end;
$$;
revoke all on function public.submit_program_proposal(uuid,text,text,text,uuid[],text) from public,anon,service_role;
grant execute on function public.submit_program_proposal(uuid,text,text,text,uuid[],text) to authenticated;

create or replace function public.submit_course_proposal(
  p_institution_id uuid,p_title text,p_code text default null,p_description text default null,
  p_program_level_id uuid default null,p_academic_year_id uuid default null,p_justification text default null
)
returns uuid language plpgsql security definer set search_path = '' as $$
begin
  return private.create_academic_catalog_proposal('course',p_institution_id,
    pg_catalog.jsonb_build_object('title',p_title,'code',p_code,'description',p_description,'program_level_id',p_program_level_id,'academic_year_id',p_academic_year_id),p_justification);
end;
$$;
revoke all on function public.submit_course_proposal(uuid,text,text,text,uuid,uuid,text) from public,anon,service_role;
grant execute on function public.submit_course_proposal(uuid,text,text,text,uuid,uuid,text) to authenticated;

create or replace function public.submit_evaluation_type_proposal(
  p_institution_id uuid,p_label text,p_code text default null,p_description text default null,p_justification text default null
)
returns uuid language plpgsql security definer set search_path = '' as $$
begin
  return private.create_academic_catalog_proposal('evaluation_type',p_institution_id,
    pg_catalog.jsonb_build_object('label',p_label,'code',p_code,'description',p_description),p_justification);
end;
$$;
revoke all on function public.submit_evaluation_type_proposal(uuid,text,text,text,text) from public,anon,service_role;
grant execute on function public.submit_evaluation_type_proposal(uuid,text,text,text,text) to authenticated;

create or replace function public.submit_evaluation_session_proposal(
  p_institution_id uuid,p_label text,p_code text default null,p_description text default null,p_justification text default null
)
returns uuid language plpgsql security definer set search_path = '' as $$
begin
  return private.create_academic_catalog_proposal('evaluation_session',p_institution_id,
    pg_catalog.jsonb_build_object('label',p_label,'code',p_code,'description',p_description),p_justification);
end;
$$;
revoke all on function public.submit_evaluation_session_proposal(uuid,text,text,text,text) from public,anon,service_role;
grant execute on function public.submit_evaluation_session_proposal(uuid,text,text,text,text) to authenticated;

create or replace function public.approve_catalog_proposal(p_proposal_id uuid,p_reason text default null)
returns uuid language plpgsql security definer set search_path = '' as $$
declare
  v_actor uuid:=auth.uid();
  v_submitter uuid;
  v_kind text;
  v_institution_id uuid;
  v_status text;
  v_target_id uuid;
  v_target_status text;
  v_existing_label text;
  v_existing_unit_type text;
  v_existing_parent_id uuid;
  v_matches integer;
  v_event_id uuid;
  v_reason text:=nullif(pg_catalog.btrim(p_reason),'');
  v_unit public.academic_unit_proposal_details%rowtype;
  v_program public.program_proposal_details%rowtype;
  v_course public.course_proposal_details%rowtype;
  v_type public.evaluation_type_proposal_details%rowtype;
  v_session public.evaluation_session_proposal_details%rowtype;
  v_unit_id uuid;
  v_link_start date;
  v_offering_status text;
  v_generated_code text;
  v_institution_detail public.institution_proposal_details%rowtype;
begin
  if v_actor is null then raise exception using errcode='42501',message='Authentication required'; end if;
  if not private.has_role('system_admin') and not private.has_role('super_admin') then
    raise exception using errcode='42501',message='Not authorized to review catalog proposals';
  end if;
  select p.submitted_by,p.proposal_kind,p.institution_context_id,p.status
    into v_submitter,v_kind,v_institution_id,v_status
    from public.catalog_proposals p where p.id=p_proposal_id for update;
  if not found or v_status<>'pending' then raise exception using errcode='P0002',message='Pending academic catalog proposal not found'; end if;
  if v_kind not in ('institution','academic_unit','program','course','evaluation_type','evaluation_session') then
    raise exception using errcode='23514',message='This proposal category is not handled by the academic catalogue workflow';
  end if;
  if v_kind<>'institution' and not exists(select 1 from public.institutions i where i.id=v_institution_id and i.status='active') then
    raise exception using errcode='23514',message='Proposal institution is no longer active';
  end if;

  if v_kind='institution' then
    select * into v_institution_detail
      from public.institution_proposal_details
      where proposal_id=p_proposal_id;
    if not found then
      raise exception using errcode='23514',message='Institution proposal requires its typed detail';
    end if;
    -- Preserve M2-A.1 serialization and matching semantics for institution names.
    perform pg_catalog.pg_advisory_xact_lock(
      19284,
      pg_catalog.hashtext(v_institution_detail.proposed_kind||':'||pg_catalog.lower(pg_catalog.btrim(v_institution_detail.proposed_name)))
    );
    select pg_catalog.count(*)::integer into v_matches
      from public.institutions i
      where i.kind=v_institution_detail.proposed_kind
        and pg_catalog.lower(pg_catalog.btrim(i.name))=pg_catalog.lower(pg_catalog.btrim(v_institution_detail.proposed_name));
    if v_matches>1 then
      raise exception using errcode='23505',message='Multiple matching institutions require catalog review';
    elsif v_matches=1 then
      select i.id,i.status into v_target_id,v_target_status
        from public.institutions i
        where i.kind=v_institution_detail.proposed_kind
          and pg_catalog.lower(pg_catalog.btrim(i.name))=pg_catalog.lower(pg_catalog.btrim(v_institution_detail.proposed_name))
        order by i.created_at,i.id
        limit 1;
      if v_target_status<>'active' then
        raise exception using errcode='23514',message='Matching institution is inactive';
      end if;
    else
      insert into public.institutions(name,kind,status)
        values(pg_catalog.btrim(v_institution_detail.proposed_name),v_institution_detail.proposed_kind,'active')
        returning id into v_target_id;
    end if;
    insert into public.catalog_proposal_results(proposal_id,proposal_kind,institution_id)
      values(p_proposal_id,'institution',v_target_id);

  elsif v_kind='academic_unit' then
    select * into v_unit from public.academic_unit_proposal_details where proposal_id=p_proposal_id;
    perform pg_catalog.pg_advisory_xact_lock(90211,pg_catalog.hashtext(v_kind||':'||v_institution_id::text||':'||coalesce(v_unit.proposed_code,pg_catalog.lower(pg_catalog.btrim(v_unit.proposed_name))||':'||pg_catalog.lower(v_unit.proposed_unit_type))));
    if v_unit.proposed_parent_unit_id is not null and not exists(select 1 from public.academic_units u where u.id=v_unit.proposed_parent_unit_id and u.institution_id=v_institution_id and u.status='active') then
      raise exception using errcode='23503',message='Academic unit parent is no longer active in the selected institution';
    end if;
    select pg_catalog.count(*)::integer into v_matches from public.academic_units x
      where x.institution_id=v_institution_id and (
        (v_unit.proposed_code is not null and pg_catalog.lower(pg_catalog.btrim(x.code))=pg_catalog.lower(pg_catalog.btrim(v_unit.proposed_code)))
        or (v_unit.proposed_code is null and pg_catalog.lower(pg_catalog.btrim(x.name))=pg_catalog.lower(pg_catalog.btrim(v_unit.proposed_name))
          and pg_catalog.lower(pg_catalog.btrim(x.unit_type))=pg_catalog.lower(pg_catalog.btrim(v_unit.proposed_unit_type))
          and x.parent_unit_id is not distinct from v_unit.proposed_parent_unit_id)
      );
    if v_matches>1 then raise exception using errcode='23505',message='Multiple matching academic units require catalogue review';
    elsif v_matches=1 then
      select x.id,x.status,x.name,x.unit_type,x.parent_unit_id into v_target_id,v_target_status,v_existing_label,v_existing_unit_type,v_existing_parent_id from public.academic_units x
        where x.institution_id=v_institution_id and (
          (v_unit.proposed_code is not null and pg_catalog.lower(pg_catalog.btrim(x.code))=pg_catalog.lower(pg_catalog.btrim(v_unit.proposed_code)))
          or (v_unit.proposed_code is null and pg_catalog.lower(pg_catalog.btrim(x.name))=pg_catalog.lower(pg_catalog.btrim(v_unit.proposed_name))
            and pg_catalog.lower(pg_catalog.btrim(x.unit_type))=pg_catalog.lower(pg_catalog.btrim(v_unit.proposed_unit_type))
            and x.parent_unit_id is not distinct from v_unit.proposed_parent_unit_id)
        ) order by x.created_at,x.id limit 1;
      if v_target_status<>'active' then raise exception using errcode='23514',message='Matching academic unit exists but is inactive'; end if;
      if v_unit.proposed_code is not null and (pg_catalog.lower(pg_catalog.btrim(v_existing_label))<>pg_catalog.lower(pg_catalog.btrim(v_unit.proposed_name))
        or pg_catalog.lower(pg_catalog.btrim(v_existing_unit_type))<>pg_catalog.lower(pg_catalog.btrim(v_unit.proposed_unit_type))
        or v_existing_parent_id is distinct from v_unit.proposed_parent_unit_id) then
        raise exception using errcode='23514',message='Matching academic unit code conflicts with proposed name, type, or parent';
      end if;
    else
      insert into public.academic_units(institution_id,parent_unit_id,unit_type,name,code,status)
        values(v_institution_id,v_unit.proposed_parent_unit_id,v_unit.proposed_unit_type,v_unit.proposed_name,v_unit.proposed_code,'active') returning id into v_target_id;
    end if;
    insert into public.catalog_proposal_results(proposal_id,proposal_kind,institution_id,academic_unit_id)
      values(p_proposal_id,v_kind,v_institution_id,v_target_id);

  elsif v_kind='program' then
    select * into v_program from public.program_proposal_details where proposal_id=p_proposal_id;
    perform pg_catalog.pg_advisory_xact_lock(90211,pg_catalog.hashtext(v_kind||':'||v_institution_id::text||':'||coalesce(v_program.proposed_code,pg_catalog.lower(pg_catalog.btrim(v_program.proposed_name)))));
    select pg_catalog.count(*)::integer into v_matches from public.programs x where x.institution_id=v_institution_id
      and ((v_program.proposed_code is not null and pg_catalog.lower(pg_catalog.btrim(x.code))=pg_catalog.lower(pg_catalog.btrim(v_program.proposed_code)))
        or (v_program.proposed_code is null and pg_catalog.lower(pg_catalog.btrim(x.name))=pg_catalog.lower(pg_catalog.btrim(v_program.proposed_name))));
    if v_matches>1 then raise exception using errcode='23505',message='Multiple matching programs require catalogue review';
    elsif v_matches=1 then
      select x.id,x.status,x.name into v_target_id,v_target_status,v_existing_label from public.programs x where x.institution_id=v_institution_id
        and ((v_program.proposed_code is not null and pg_catalog.lower(pg_catalog.btrim(x.code))=pg_catalog.lower(pg_catalog.btrim(v_program.proposed_code)))
          or (v_program.proposed_code is null and pg_catalog.lower(pg_catalog.btrim(x.name))=pg_catalog.lower(pg_catalog.btrim(v_program.proposed_name))))
        order by x.created_at,x.id limit 1;
      if v_target_status<>'active' then raise exception using errcode='23514',message='Matching program exists but is inactive'; end if;
      if v_program.proposed_code is not null and pg_catalog.lower(pg_catalog.btrim(v_existing_label))<>pg_catalog.lower(pg_catalog.btrim(v_program.proposed_name)) then
        raise exception using errcode='23514',message='Matching program code conflicts with proposed name';
      end if;
    else
      insert into public.programs(institution_id,name,code,status)
        values(v_institution_id,v_program.proposed_name,v_program.proposed_code,'active') returning id into v_target_id;
    end if;
    for v_unit_id in select d.academic_unit_id from public.program_proposal_academic_units d where d.proposal_id=p_proposal_id loop
      if not exists(select 1 from public.academic_units u where u.id=v_unit_id and u.institution_id=v_institution_id and u.status='active') then
        raise exception using errcode='23503',message='Program unit is no longer active in the selected institution';
      end if;
      select greatest(current_date,coalesce(pg_catalog.max(link.valid_from)+1,current_date),coalesce(pg_catalog.max(link.valid_to)+1,current_date))
        into v_link_start from public.program_academic_units link
        where link.program_id=v_target_id and link.academic_unit_id=v_unit_id;
      insert into public.program_academic_units(program_id,academic_unit_id,institution_id,valid_from)
        values(v_target_id,v_unit_id,v_institution_id,v_link_start)
        on conflict(program_id,academic_unit_id) where valid_to is null do nothing;
    end loop;
    insert into public.catalog_proposal_results(proposal_id,proposal_kind,institution_id,program_id)
      values(p_proposal_id,v_kind,v_institution_id,v_target_id);

  elsif v_kind='course' then
    select * into v_course from public.course_proposal_details where proposal_id=p_proposal_id;
    v_generated_code:=coalesce(v_course.proposed_code,'proposal-'||pg_catalog.replace(p_proposal_id::text,'-',''));
    perform pg_catalog.pg_advisory_xact_lock(90211,pg_catalog.hashtext(v_kind||':'||v_institution_id::text||':'||coalesce(v_course.proposed_code,pg_catalog.lower(pg_catalog.btrim(v_course.proposed_title)))));
    select pg_catalog.count(*)::integer into v_matches from public.courses x where x.institution_id=v_institution_id
      and ((v_course.proposed_code is not null and pg_catalog.lower(pg_catalog.btrim(x.code))=pg_catalog.lower(pg_catalog.btrim(v_course.proposed_code)))
        or (v_course.proposed_code is null and pg_catalog.lower(pg_catalog.btrim(x.title))=pg_catalog.lower(pg_catalog.btrim(v_course.proposed_title))));
    if v_matches>1 then raise exception using errcode='23505',message='Multiple matching courses require catalogue review';
    elsif v_matches=1 then
      select x.id,x.status,x.title into v_target_id,v_target_status,v_existing_label from public.courses x where x.institution_id=v_institution_id
        and ((v_course.proposed_code is not null and pg_catalog.lower(pg_catalog.btrim(x.code))=pg_catalog.lower(pg_catalog.btrim(v_course.proposed_code)))
          or (v_course.proposed_code is null and pg_catalog.lower(pg_catalog.btrim(x.title))=pg_catalog.lower(pg_catalog.btrim(v_course.proposed_title))))
        order by x.created_at,x.id limit 1;
      if v_target_status<>'active' then raise exception using errcode='23514',message='Matching course exists but is inactive'; end if;
      if v_course.proposed_code is not null and pg_catalog.lower(pg_catalog.btrim(v_existing_label))<>pg_catalog.lower(pg_catalog.btrim(v_course.proposed_title)) then
        raise exception using errcode='23514',message='Matching course code conflicts with proposed title';
      end if;
    else
      insert into public.courses(institution_id,code,title,description,status)
        values(v_institution_id,v_generated_code,v_course.proposed_title,v_course.proposed_description,'active') returning id into v_target_id;
    end if;
    if v_course.proposed_program_level_id is not null then
      if not exists(select 1 from public.program_levels pl join public.programs p on p.id=pl.program_id and p.institution_id=pl.institution_id
        join public.academic_levels al on al.code=pl.level_code join public.academic_years y on y.institution_id=pl.institution_id
        where pl.id=v_course.proposed_program_level_id and pl.institution_id=v_institution_id and y.id=v_course.proposed_academic_year_id
          and p.status='active' and al.status='active' and y.status='active') then
        raise exception using errcode='23503',message='Course context is no longer active or coherent';
      end if;
      select o.status into v_offering_status from public.course_offerings o where o.course_id=v_target_id
        and o.program_level_id=v_course.proposed_program_level_id and o.academic_year_id=v_course.proposed_academic_year_id;
      if found and v_offering_status<>'active' then raise exception using errcode='23514',message='Matching course offering exists but is inactive'; end if;
      if not found then
        insert into public.course_offerings(institution_id,course_id,program_level_id,academic_year_id,status)
          values(v_institution_id,v_target_id,v_course.proposed_program_level_id,v_course.proposed_academic_year_id,'active');
      end if;
    end if;
    insert into public.catalog_proposal_results(proposal_id,proposal_kind,institution_id,course_id)
      values(p_proposal_id,v_kind,v_institution_id,v_target_id);

  elsif v_kind='evaluation_type' then
    select * into v_type from public.evaluation_type_proposal_details where proposal_id=p_proposal_id;
    v_generated_code:=coalesce(v_type.proposed_code,'proposal-'||pg_catalog.replace(p_proposal_id::text,'-',''));
    perform pg_catalog.pg_advisory_xact_lock(90211,pg_catalog.hashtext(v_kind||':'||v_institution_id::text||':'||coalesce(v_type.proposed_code,pg_catalog.lower(pg_catalog.btrim(v_type.proposed_label)))));
    select pg_catalog.count(*)::integer into v_matches from public.evaluation_types x where x.institution_id=v_institution_id
      and ((v_type.proposed_code is not null and pg_catalog.lower(pg_catalog.btrim(x.code))=pg_catalog.lower(pg_catalog.btrim(v_type.proposed_code)))
        or (v_type.proposed_code is null and pg_catalog.lower(pg_catalog.btrim(x.label))=pg_catalog.lower(pg_catalog.btrim(v_type.proposed_label))));
    if v_matches>1 then raise exception using errcode='23505',message='Multiple matching evaluation types require catalogue review';
    elsif v_matches=1 then
      select x.id,x.status,x.label into v_target_id,v_target_status,v_existing_label from public.evaluation_types x where x.institution_id=v_institution_id
        and ((v_type.proposed_code is not null and pg_catalog.lower(pg_catalog.btrim(x.code))=pg_catalog.lower(pg_catalog.btrim(v_type.proposed_code)))
          or (v_type.proposed_code is null and pg_catalog.lower(pg_catalog.btrim(x.label))=pg_catalog.lower(pg_catalog.btrim(v_type.proposed_label))))
        order by x.created_at,x.id limit 1;
      if v_target_status<>'active' then raise exception using errcode='23514',message='Matching evaluation type exists but is inactive'; end if;
      if v_type.proposed_code is not null and pg_catalog.lower(pg_catalog.btrim(v_existing_label))<>pg_catalog.lower(pg_catalog.btrim(v_type.proposed_label)) then
        raise exception using errcode='23514',message='Matching evaluation type code conflicts with proposed label';
      end if;
    else
      insert into public.evaluation_types(institution_id,code,label,status,created_by)
        values(v_institution_id,v_generated_code,v_type.proposed_label,'active',v_actor) returning id into v_target_id;
    end if;
    insert into public.catalog_proposal_results(proposal_id,proposal_kind,institution_id,evaluation_type_id)
      values(p_proposal_id,v_kind,v_institution_id,v_target_id);

  else
    select * into v_session from public.evaluation_session_proposal_details where proposal_id=p_proposal_id;
    v_generated_code:=coalesce(v_session.proposed_code,'proposal-'||pg_catalog.replace(p_proposal_id::text,'-',''));
    perform pg_catalog.pg_advisory_xact_lock(90211,pg_catalog.hashtext(v_kind||':'||v_institution_id::text||':'||coalesce(v_session.proposed_code,pg_catalog.lower(pg_catalog.btrim(v_session.proposed_label)))));
    select pg_catalog.count(*)::integer into v_matches from public.evaluation_sessions x where x.institution_id=v_institution_id
      and ((v_session.proposed_code is not null and pg_catalog.lower(pg_catalog.btrim(x.code))=pg_catalog.lower(pg_catalog.btrim(v_session.proposed_code)))
        or (v_session.proposed_code is null and pg_catalog.lower(pg_catalog.btrim(x.label))=pg_catalog.lower(pg_catalog.btrim(v_session.proposed_label))));
    if v_matches>1 then raise exception using errcode='23505',message='Multiple matching evaluation sessions require catalogue review';
    elsif v_matches=1 then
      select x.id,x.status,x.label into v_target_id,v_target_status,v_existing_label from public.evaluation_sessions x where x.institution_id=v_institution_id
        and ((v_session.proposed_code is not null and pg_catalog.lower(pg_catalog.btrim(x.code))=pg_catalog.lower(pg_catalog.btrim(v_session.proposed_code)))
          or (v_session.proposed_code is null and pg_catalog.lower(pg_catalog.btrim(x.label))=pg_catalog.lower(pg_catalog.btrim(v_session.proposed_label))))
        order by x.created_at,x.id limit 1;
      if v_target_status<>'active' then raise exception using errcode='23514',message='Matching evaluation session exists but is inactive'; end if;
      if v_session.proposed_code is not null and pg_catalog.lower(pg_catalog.btrim(v_existing_label))<>pg_catalog.lower(pg_catalog.btrim(v_session.proposed_label)) then
        raise exception using errcode='23514',message='Matching evaluation session code conflicts with proposed label';
      end if;
    else
      insert into public.evaluation_sessions(institution_id,code,label,status,created_by)
        values(v_institution_id,v_generated_code,v_session.proposed_label,'active',v_actor) returning id into v_target_id;
    end if;
    insert into public.catalog_proposal_results(proposal_id,proposal_kind,institution_id,evaluation_session_id)
      values(p_proposal_id,v_kind,v_institution_id,v_target_id);
  end if;

  insert into public.catalog_proposal_events(proposal_id,actor_user_id,action,from_status,to_status,reason)
    values(p_proposal_id,v_actor,'approved','pending','approved',v_reason) returning id into v_event_id;
  update public.catalog_proposals set status='approved' where id=p_proposal_id;
  insert into public.catalog_proposal_notifications(proposal_id,decision_event_id,recipient_user_id)
    values(p_proposal_id,v_event_id,v_submitter);
  return v_target_id;
end;
$$;
revoke all on function public.approve_catalog_proposal(uuid,text) from public,anon,service_role;
grant execute on function public.approve_catalog_proposal(uuid,text) to authenticated;

create or replace function public.reject_catalog_proposal(p_proposal_id uuid,p_reason text)
returns uuid language plpgsql security definer set search_path = '' as $$
declare
  v_actor uuid:=auth.uid();
  v_submitter uuid;
  v_kind text;
  v_event_id uuid;
begin
  if v_actor is null then raise exception using errcode='42501',message='Authentication required'; end if;
  if not private.has_role('system_admin') and not private.has_role('super_admin') then
    raise exception using errcode='42501',message='Not authorized to review catalog proposals';
  end if;
  if p_reason is null or pg_catalog.btrim(p_reason)='' then raise exception using errcode='22023',message='A non-empty rejection reason is required'; end if;
  select p.submitted_by,p.proposal_kind into v_submitter,v_kind from public.catalog_proposals p
    where p.id=p_proposal_id and p.status='pending' for update;
  if not found then raise exception using errcode='P0002',message='Pending academic catalog proposal not found'; end if;
  if v_kind not in ('institution','academic_unit','program','course','evaluation_type','evaluation_session') then
    raise exception using errcode='23514',message='This proposal category is not handled by the academic catalogue workflow';
  end if;
  insert into public.catalog_proposal_events(proposal_id,actor_user_id,action,from_status,to_status,reason)
    values(p_proposal_id,v_actor,'rejected','pending','rejected',pg_catalog.btrim(p_reason)) returning id into v_event_id;
  update public.catalog_proposals set status='rejected' where id=p_proposal_id;
  insert into public.catalog_proposal_notifications(proposal_id,decision_event_id,recipient_user_id)
    values(p_proposal_id,v_event_id,v_submitter);
  return v_event_id;
end;
$$;
revoke all on function public.reject_catalog_proposal(uuid,text) from public,anon,service_role;
grant execute on function public.reject_catalog_proposal(uuid,text) to authenticated;

comment on table public.catalog_proposals is
  'M2-A catalog proposals; M2-A.2 enables five typed academic catalogue categories while preserving institution proposals.';
comment on table public.catalog_proposal_results is
  'Typed, institution-consistent FK result for the canonical row created or reused by approval.';
comment on column public.catalog_proposals.possible_duplicate is
  'Submission-time hint indicating a matching canonical item; it never blocks submission or replaces review.';
comment on function public.approve_catalog_proposal(uuid,text) is
  'Atomically approves a typed academic catalogue proposal, writes its typed result, audit event and notification, and never creates affiliations.';

commit;
