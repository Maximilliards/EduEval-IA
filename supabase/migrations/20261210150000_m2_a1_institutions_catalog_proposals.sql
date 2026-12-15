-- M2-A.1: institution catalogue lifecycle and institution-only catalogue proposals.
-- Additive migration based on the local M1 schema; no institutional affiliations are created here.
begin;

-- Preserve existing catalogue entries. M1 rows were already selectable, so initialize them active;
-- use created_at as the best available historical value for updated_at.
alter table public.institutions
  add column status text,
  add column updated_at timestamptz;

update public.institutions
set status = 'active',
    updated_at = created_at
where status is null or updated_at is null;

alter table public.institutions
  alter column status set default 'active',
  alter column status set not null,
  alter column updated_at set default pg_catalog.now(),
  alter column updated_at set not null,
  add constraint institutions_status_valid
    check (status in ('active', 'inactive'));

create index institutions_status_kind_name_idx
  on public.institutions (status, kind, (pg_catalog.lower(pg_catalog.btrim(name))));

create or replace function public.set_institution_updated_at()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  new.updated_at := pg_catalog.now();
  return new;
end;
$$;
revoke all on function public.set_institution_updated_at() from public, anon, authenticated, service_role;
create trigger institutions_set_updated_at
  before update on public.institutions
  for each row execute function public.set_institution_updated_at();

create table public.institution_brand_assets (
  id uuid primary key default gen_random_uuid(),
  institution_id uuid not null
    references public.institutions (id) on delete restrict,
  storage_path text not null,
  mime_type text not null,
  byte_size bigint not null,
  checksum text not null,
  valid_from timestamptz not null default pg_catalog.now(),
  valid_to timestamptz,
  created_by uuid default auth.uid()
    references public.profiles (id) on delete set null,
  created_at timestamptz not null default pg_catalog.now(),
  constraint institution_brand_assets_path_nonblank check (pg_catalog.btrim(storage_path) <> ''),
  constraint institution_brand_assets_mime_nonblank check (pg_catalog.btrim(mime_type) <> ''),
  constraint institution_brand_assets_size_positive check (byte_size > 0),
  constraint institution_brand_assets_checksum_nonblank check (pg_catalog.btrim(checksum) <> ''),
  constraint institution_brand_assets_validity check (valid_to is null or valid_to > valid_from),
  constraint institution_brand_assets_path_unique unique (storage_path)
);
create index institution_brand_assets_by_institution_validity
  on public.institution_brand_assets (institution_id, valid_from desc, valid_to);
create unique index institution_brand_assets_one_open_asset
  on public.institution_brand_assets (institution_id)
  where valid_to is null;

create table public.catalog_proposals (
  id uuid primary key default gen_random_uuid(),
  submitted_by uuid not null
    references public.profiles (id) on delete restrict,
  proposal_kind text not null default 'institution',
  institution_context_id uuid
    references public.institutions (id) on delete restrict,
  status text not null default 'pending',
  created_at timestamptz not null default pg_catalog.now(),
  updated_at timestamptz not null default pg_catalog.now(),
  constraint catalog_proposals_kind_m2a1_check
    check (proposal_kind = 'institution'),
  constraint catalog_proposals_status_check
    check (status in ('pending', 'approved', 'rejected')),
  constraint catalog_proposals_id_kind_unique unique (id, proposal_kind)
);
create index catalog_proposals_by_status_time
  on public.catalog_proposals (status, created_at, id);
create index catalog_proposals_by_submitter_time
  on public.catalog_proposals (submitted_by, created_at desc);
create index catalog_proposals_by_context
  on public.catalog_proposals (institution_context_id)
  where institution_context_id is not null;

create table public.institution_proposal_details (
  proposal_id uuid primary key,
  proposal_kind text not null default 'institution',
  proposed_name text not null,
  proposed_kind text not null,
  created_at timestamptz not null default pg_catalog.now(),
  constraint institution_proposal_details_kind_check
    check (proposal_kind = 'institution'),
  constraint institution_proposal_details_name_nonblank
    check (pg_catalog.btrim(proposed_name) <> ''),
  constraint institution_proposal_details_institution_kind_check
    check (proposed_kind in ('university', 'ipes')),
  constraint institution_proposal_details_parent_fk
    foreign key (proposal_id, proposal_kind)
    references public.catalog_proposals (id, proposal_kind) on delete restrict
);

create table public.catalog_proposal_events (
  id uuid primary key default gen_random_uuid(),
  proposal_id uuid not null
    references public.catalog_proposals (id) on delete restrict,
  actor_user_id uuid,
  action text not null,
  from_status text,
  to_status text not null,
  reason text,
  occurred_at timestamptz not null default pg_catalog.now(),
  constraint catalog_proposal_events_action_status_check check (
    (action = 'submitted' and from_status is null and to_status = 'pending' and reason is null)
    or (action = 'approved' and from_status = 'pending' and to_status = 'approved')
    or (action = 'rejected' and from_status = 'pending' and to_status = 'rejected'
        and reason is not null and pg_catalog.btrim(reason) <> '')
  ),
  constraint catalog_proposal_events_id_proposal_unique unique (id, proposal_id)
);
create index catalog_proposal_events_by_proposal_time
  on public.catalog_proposal_events (proposal_id, occurred_at, id);

create table public.catalog_proposal_results (
  proposal_id uuid primary key,
  proposal_kind text not null default 'institution',
  institution_id uuid not null
    references public.institutions (id) on delete restrict,
  created_at timestamptz not null default pg_catalog.now(),
  constraint catalog_proposal_results_kind_check
    check (proposal_kind = 'institution'),
  constraint catalog_proposal_results_parent_fk
    foreign key (proposal_id, proposal_kind)
    references public.catalog_proposals (id, proposal_kind) on delete restrict
);
create index catalog_proposal_results_by_institution
  on public.catalog_proposal_results (institution_id);

create table public.catalog_proposal_notifications (
  id uuid primary key default gen_random_uuid(),
  proposal_id uuid not null,
  decision_event_id uuid not null,
  recipient_user_id uuid not null
    references public.profiles (id) on delete cascade,
  sent_at timestamptz not null default pg_catalog.now(),
  read_at timestamptz,
  constraint catalog_proposal_notifications_decision_fk
    foreign key (decision_event_id, proposal_id)
    references public.catalog_proposal_events (id, proposal_id) on delete restrict,
  constraint catalog_proposal_notifications_event_recipient_unique
    unique (decision_event_id, recipient_user_id)
);
create index catalog_proposal_notifications_unread_by_recipient
  on public.catalog_proposal_notifications (recipient_user_id, sent_at desc)
  where read_at is null;
create index catalog_proposal_notifications_by_recipient
  on public.catalog_proposal_notifications (recipient_user_id);
create index catalog_proposal_notifications_by_decision_event
  on public.catalog_proposal_notifications (decision_event_id, proposal_id);

alter table public.institution_brand_assets enable row level security;
alter table public.catalog_proposals enable row level security;
alter table public.institution_proposal_details enable row level security;
alter table public.catalog_proposal_events enable row level security;
alter table public.catalog_proposal_results enable row level security;
alter table public.catalog_proposal_notifications enable row level security;

-- Least-privilege API surface. Proposal lifecycle writes happen only through the RPCs below.
revoke all on public.institution_brand_assets, public.catalog_proposals,
  public.institution_proposal_details, public.catalog_proposal_events,
  public.catalog_proposal_results, public.catalog_proposal_notifications
  from public, anon, authenticated, service_role;

grant select on public.institution_brand_assets, public.catalog_proposals,
  public.institution_proposal_details, public.catalog_proposal_events,
  public.catalog_proposal_results, public.catalog_proposal_notifications
  to authenticated;
grant insert (institution_id, storage_path, mime_type, byte_size, checksum, valid_from, valid_to)
  on public.institution_brand_assets to authenticated;
grant update (valid_to)
  on public.institution_brand_assets to authenticated;
grant update (read_at)
  on public.catalog_proposal_notifications to authenticated;

create policy institution_brand_assets_select_authenticated
  on public.institution_brand_assets for select to authenticated using (true);
create policy institution_brand_assets_insert_catalog_admin
  on public.institution_brand_assets for insert to authenticated
  with check (
    created_by = (select auth.uid())
    and ((select private.has_role('system_admin')) or (select private.has_role('super_admin')))
  );
create policy institution_brand_assets_update_catalog_admin
  on public.institution_brand_assets for update to authenticated
  using ((select private.has_role('system_admin')) or (select private.has_role('super_admin')))
  with check ((select private.has_role('system_admin')) or (select private.has_role('super_admin')));

create policy catalog_proposals_select_owner_or_reviewer
  on public.catalog_proposals for select to authenticated
  using (
    submitted_by = (select auth.uid())
    or (select private.has_role('system_admin'))
    or (select private.has_role('super_admin'))
  );

create policy institution_proposal_details_select_owner_or_reviewer
  on public.institution_proposal_details for select to authenticated
  using (exists (
    select 1 from public.catalog_proposals p
    where p.id = institution_proposal_details.proposal_id
      and (p.submitted_by = (select auth.uid())
        or (select private.has_role('system_admin'))
        or (select private.has_role('super_admin')))
  ));

create policy catalog_proposal_events_select_owner_or_reviewer
  on public.catalog_proposal_events for select to authenticated
  using (exists (
    select 1 from public.catalog_proposals p
    where p.id = catalog_proposal_events.proposal_id
      and (p.submitted_by = (select auth.uid())
        or (select private.has_role('system_admin'))
        or (select private.has_role('super_admin')))
  ));

create policy catalog_proposal_results_select_owner_or_reviewer
  on public.catalog_proposal_results for select to authenticated
  using (exists (
    select 1 from public.catalog_proposals p
    where p.id = catalog_proposal_results.proposal_id
      and (p.submitted_by = (select auth.uid())
        or (select private.has_role('system_admin'))
        or (select private.has_role('super_admin')))
  ));

create policy catalog_proposal_notifications_select_recipient
  on public.catalog_proposal_notifications for select to authenticated
  using (recipient_user_id = (select auth.uid()));
create policy catalog_proposal_notifications_update_recipient
  on public.catalog_proposal_notifications for update to authenticated
  using (recipient_user_id = (select auth.uid()))
  with check (recipient_user_id = (select auth.uid()));

create or replace function public.set_catalog_proposal_updated_at()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  new.updated_at := pg_catalog.now();
  return new;
end;
$$;
revoke all on function public.set_catalog_proposal_updated_at() from public, anon, authenticated, service_role;
create trigger catalog_proposals_set_updated_at
  before update on public.catalog_proposals
  for each row execute function public.set_catalog_proposal_updated_at();

create or replace function private.assert_catalog_proposal_integrity(p_proposal_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_kind text;
  v_status text;
begin
  select p.proposal_kind, p.status
    into v_kind, v_status
    from public.catalog_proposals p
    where p.id = p_proposal_id;
  if not found then
    return;
  end if;

  if not exists (
    select 1 from public.institution_proposal_details d
    where d.proposal_id = p_proposal_id and d.proposal_kind = v_kind
  ) then
    raise exception using errcode = '23514', message = 'Institution proposal requires its typed detail';
  end if;

  if v_status = 'approved' then
    if not exists (
      select 1 from public.catalog_proposal_results r
      where r.proposal_id = p_proposal_id and r.proposal_kind = v_kind
    ) then
      raise exception using errcode = '23514', message = 'Approved proposal requires its canonical result';
    end if;
  elsif exists (
    select 1 from public.catalog_proposal_results r where r.proposal_id = p_proposal_id
  ) then
    raise exception using errcode = '23514', message = 'Only an approved proposal may have a canonical result';
  end if;
end;
$$;
revoke all on function private.assert_catalog_proposal_integrity(uuid) from public, anon, authenticated, service_role;

create or replace function private.check_catalog_proposal_integrity()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform private.assert_catalog_proposal_integrity(new.id);
  return null;
end;
$$;
revoke all on function private.check_catalog_proposal_integrity() from public, anon, authenticated, service_role;
create constraint trigger catalog_proposal_integrity_check
  after insert or update on public.catalog_proposals
  deferrable initially deferred
  for each row execute function private.check_catalog_proposal_integrity();

create or replace function private.check_catalog_proposal_result_integrity()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if tg_op = 'UPDATE' or tg_op = 'DELETE' then
    perform private.assert_catalog_proposal_integrity(old.proposal_id);
  end if;
  if tg_op <> 'DELETE' then
    perform private.assert_catalog_proposal_integrity(new.proposal_id);
  end if;
  return null;
end;
$$;
revoke all on function private.check_catalog_proposal_result_integrity() from public, anon, authenticated, service_role;
create constraint trigger catalog_proposal_result_integrity_check
  after insert or update or delete on public.catalog_proposal_results
  deferrable initially deferred
  for each row execute function private.check_catalog_proposal_result_integrity();
create or replace function public.submit_institution_proposal(
  p_proposed_name text,
  p_proposed_kind text,
  p_institution_context_id uuid default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_name text := pg_catalog.btrim(p_proposed_name);
  v_proposal_id uuid;
begin
  if v_actor is null then
    raise exception using errcode = '42501', message = 'Authentication required';
  end if;
  if v_name is null or v_name = '' then
    raise exception using errcode = '22023', message = 'Institution name is required';
  end if;
  if p_proposed_kind is null or p_proposed_kind not in ('university', 'ipes') then
    raise exception using errcode = '22023', message = 'Institution kind must be university or ipes';
  end if;

  insert into public.catalog_proposals (submitted_by, proposal_kind, institution_context_id)
  values (v_actor, 'institution', p_institution_context_id)
  returning id into v_proposal_id;

  insert into public.institution_proposal_details (proposal_id, proposal_kind, proposed_name, proposed_kind)
  values (v_proposal_id, 'institution', v_name, p_proposed_kind);

  insert into public.catalog_proposal_events
    (proposal_id, actor_user_id, action, from_status, to_status, reason)
  values (v_proposal_id, v_actor, 'submitted', null, 'pending', null);

  return v_proposal_id;
end;
$$;
revoke all on function public.submit_institution_proposal(text, text, uuid) from public, anon, service_role;
grant execute on function public.submit_institution_proposal(text, text, uuid) to authenticated;

create or replace function public.approve_institution_proposal(
  p_proposal_id uuid,
  p_reason text default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_submitter uuid;
  v_name text;
  v_kind text;
  v_proposal_kind text;
  v_institution_id uuid;
  v_existing_status text;
  v_matches integer;
  v_event_id uuid;
  v_reason text := nullif(pg_catalog.btrim(p_reason), '');
begin
  if v_actor is null then
    raise exception using errcode = '42501', message = 'Authentication required';
  end if;
  if not private.has_role('system_admin') and not private.has_role('super_admin') then
    raise exception using errcode = '42501', message = 'Not authorized to review catalog proposals';
  end if;

  select p.submitted_by, p.proposal_kind, d.proposed_name, d.proposed_kind
    into v_submitter, v_proposal_kind, v_name, v_kind
    from public.catalog_proposals p
    join public.institution_proposal_details d on d.proposal_id = p.id
    where p.id = p_proposal_id and p.status = 'pending'
    for update of p, d;
  if not found then
    raise exception using errcode = 'P0002', message = 'Pending institution proposal not found';
  end if;
  if v_proposal_kind <> 'institution' then
    raise exception using errcode = '23514', message = 'Only institution proposals are enabled in M2-A.1';
  end if;

  -- Serialize approvals for the same normalized label without adding a risky unique
  -- constraint over pre-existing M1 catalogue rows.
  perform pg_catalog.pg_advisory_xact_lock(
    19284,
    pg_catalog.hashtext(v_kind || ':' || pg_catalog.lower(pg_catalog.btrim(v_name)))
  );

  select count(*)::integer into v_matches
    from public.institutions i
    where i.kind = v_kind
      and pg_catalog.lower(pg_catalog.btrim(i.name)) = pg_catalog.lower(pg_catalog.btrim(v_name));

  if v_matches > 1 then
    raise exception using errcode = '23505', message = 'Multiple matching institutions require catalog review';
  elsif v_matches = 1 then
    select i.id, i.status into v_institution_id, v_existing_status
      from public.institutions i
      where i.kind = v_kind
        and pg_catalog.lower(pg_catalog.btrim(i.name)) = pg_catalog.lower(pg_catalog.btrim(v_name))
      order by i.created_at, i.id
      limit 1;
    if v_existing_status <> 'active' then
      raise exception using errcode = '23514', message = 'Matching institution is inactive';
    end if;
  else
    insert into public.institutions (name, kind, status)
    values (pg_catalog.btrim(v_name), v_kind, 'active')
    returning id into v_institution_id;
  end if;

  insert into public.catalog_proposal_results (proposal_id, proposal_kind, institution_id)
  values (p_proposal_id, 'institution', v_institution_id);

  insert into public.catalog_proposal_events
    (proposal_id, actor_user_id, action, from_status, to_status, reason)
  values (p_proposal_id, v_actor, 'approved', 'pending', 'approved', v_reason)
  returning id into v_event_id;

  update public.catalog_proposals
    set status = 'approved'
    where id = p_proposal_id;

  insert into public.catalog_proposal_notifications
    (proposal_id, decision_event_id, recipient_user_id)
  values (p_proposal_id, v_event_id, v_submitter);

  -- Deliberately no write to public.user_institutions.
  return v_institution_id;
end;
$$;
revoke all on function public.approve_institution_proposal(uuid, text) from public, anon, service_role;
grant execute on function public.approve_institution_proposal(uuid, text) to authenticated;

create or replace function public.reject_institution_proposal(
  p_proposal_id uuid,
  p_reason text
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_submitter uuid;
  v_event_id uuid;
begin
  if v_actor is null then
    raise exception using errcode = '42501', message = 'Authentication required';
  end if;
  if not private.has_role('system_admin') and not private.has_role('super_admin') then
    raise exception using errcode = '42501', message = 'Not authorized to review catalog proposals';
  end if;
  if p_reason is null or pg_catalog.btrim(p_reason) = '' then
    raise exception using errcode = '22023', message = 'A non-empty rejection reason is required';
  end if;

  select p.submitted_by into v_submitter
    from public.catalog_proposals p
    where p.id = p_proposal_id
      and p.proposal_kind = 'institution'
      and p.status = 'pending'
    for update;
  if not found then
    raise exception using errcode = 'P0002', message = 'Pending institution proposal not found';
  end if;

  insert into public.catalog_proposal_events
    (proposal_id, actor_user_id, action, from_status, to_status, reason)
  values (p_proposal_id, v_actor, 'rejected', 'pending', 'rejected', pg_catalog.btrim(p_reason))
  returning id into v_event_id;

  update public.catalog_proposals
    set status = 'rejected'
    where id = p_proposal_id;

  insert into public.catalog_proposal_notifications
    (proposal_id, decision_event_id, recipient_user_id)
  values (p_proposal_id, v_event_id, v_submitter);

  return v_event_id;
end;
$$;
revoke all on function public.reject_institution_proposal(uuid, text) from public, anon, service_role;
grant execute on function public.reject_institution_proposal(uuid, text) to authenticated;

comment on table public.institution_brand_assets is
  'Institution logo metadata and validity history; storage objects remain in a separately protected private bucket.';
comment on table public.catalog_proposals is
  'M2-A.1 common proposal parent; only proposal_kind institution is enabled in this migration.';
comment on function public.approve_institution_proposal(uuid, text) is
  'Atomically resolves a pending institution proposal; it never creates an affiliation.';

commit;


