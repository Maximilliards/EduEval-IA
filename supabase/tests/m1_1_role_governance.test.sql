begin;
select plan(99);

-- Per-run identities are random and transaction-scoped; no persistent fixture data is created.
create temporary table m11_test_users (
  label text primary key,
  user_id uuid not null default gen_random_uuid()
) on commit drop;
insert into pg_temp.m11_test_users (label) values
  ('super_a'), ('super_b'), ('super_c'), ('system'), ('technical'),
  ('commercial'), ('support'), ('teacher'), ('grant_target'),
  ('revoke_target'), ('missing_target');
grant select on table pg_temp.m11_test_users to authenticated;

insert into auth.users (id, aud, role, email, encrypted_password, raw_app_meta_data, raw_user_meta_data)
select user_id, 'authenticated', 'authenticated',
       'm11-' || label || '-' || replace(user_id::text, '-', '') || '@example.test',
       '', '{}', '{}'
from pg_temp.m11_test_users
where label <> 'missing_target';

-- Explicit role fixtures use exactly the six M1 role codes.
insert into public.user_roles (user_id, role_code) values
  ((select user_id from pg_temp.m11_test_users where label = 'super_a'), 'super_admin'),
  ((select user_id from pg_temp.m11_test_users where label = 'super_b'), 'super_admin'),
  ((select user_id from pg_temp.m11_test_users where label = 'super_c'), 'super_admin'),
  ((select user_id from pg_temp.m11_test_users where label = 'system'), 'system_admin'),
  ((select user_id from pg_temp.m11_test_users where label = 'technical'), 'technical_admin'),
  ((select user_id from pg_temp.m11_test_users where label = 'commercial'), 'commercial_admin'),
  ((select user_id from pg_temp.m11_test_users where label = 'support'), 'support_admin'),
  ((select user_id from pg_temp.m11_test_users where label = 'teacher'), 'teacher'),
  ((select user_id from pg_temp.m11_test_users where label = 'revoke_target'), 'teacher'),
  ((select user_id from pg_temp.m11_test_users where label = 'revoke_target'), 'system_admin'),
  ((select user_id from pg_temp.m11_test_users where label = 'revoke_target'), 'technical_admin'),
  ((select user_id from pg_temp.m11_test_users where label = 'revoke_target'), 'commercial_admin'),
  ((select user_id from pg_temp.m11_test_users where label = 'revoke_target'), 'support_admin'),
  ((select user_id from pg_temp.m11_test_users where label = 'revoke_target'), 'super_admin');

select is(
  (select count(*)::integer from public.profiles
   where id in (select user_id from pg_temp.m11_test_users where label <> 'missing_target')),
  10, 'auth.users fixtures create profiles with the same generated UUIDs'
);
select is(
  (select count(*)::integer from public.roles
   where code in ('teacher','system_admin','technical_admin','commercial_admin','support_admin','super_admin')),
  6, 'the six expected M1 role codes exist'
);

set local role authenticated;
select set_config('request.jwt.claim.role', 'authenticated', true);
select set_config('request.jwt.claim.sub', (select user_id::text from pg_temp.m11_test_users where label = 'super_a'), true);

select lives_ok(format('select public.manage_user_role(%L::uuid, %L, %L, %L)', (select user_id::text from pg_temp.m11_test_users where label = 'grant_target'), 'teacher', 'grant', 'M1.1 grant teacher'), 'super_admin grants teacher');
select lives_ok(format('select public.manage_user_role(%L::uuid, %L, %L, %L)', (select user_id::text from pg_temp.m11_test_users where label = 'grant_target'), 'system_admin', 'grant', 'M1.1 grant system_admin'), 'super_admin grants system_admin');
select lives_ok(format('select public.manage_user_role(%L::uuid, %L, %L, %L)', (select user_id::text from pg_temp.m11_test_users where label = 'grant_target'), 'technical_admin', 'grant', 'M1.1 grant technical_admin'), 'super_admin grants technical_admin');
select lives_ok(format('select public.manage_user_role(%L::uuid, %L, %L, %L)', (select user_id::text from pg_temp.m11_test_users where label = 'grant_target'), 'commercial_admin', 'grant', 'M1.1 grant commercial_admin'), 'super_admin grants commercial_admin');
select lives_ok(format('select public.manage_user_role(%L::uuid, %L, %L, %L)', (select user_id::text from pg_temp.m11_test_users where label = 'grant_target'), 'support_admin', 'grant', 'M1.1 grant support_admin'), 'super_admin grants support_admin');
select lives_ok(format('select public.manage_user_role(%L::uuid, %L, %L, %L)', (select user_id::text from pg_temp.m11_test_users where label = 'grant_target'), 'super_admin', 'grant', 'M1.1 grant super_admin'), 'super_admin grants super_admin to another user');
select throws_ok(format('select public.manage_user_role(%L::uuid, %L, %L, %L)', (select user_id::text from pg_temp.m11_test_users where label = 'grant_target'), 'teacher', 'grant', 'duplicate assignment'), '23505', 'Role is already active for this user', 'duplicate grant is rejected');

select lives_ok(format('select public.manage_user_role(%L::uuid, %L, %L, %L)', (select user_id::text from pg_temp.m11_test_users where label = 'grant_target'), 'teacher', 'revoke', 'M1.1 revoke teacher'), 'super_admin revokes teacher');
select lives_ok(format('select public.manage_user_role(%L::uuid, %L, %L, %L)', (select user_id::text from pg_temp.m11_test_users where label = 'grant_target'), 'system_admin', 'revoke', 'M1.1 revoke system_admin'), 'super_admin revokes system_admin');
select lives_ok(format('select public.manage_user_role(%L::uuid, %L, %L, %L)', (select user_id::text from pg_temp.m11_test_users where label = 'grant_target'), 'technical_admin', 'revoke', 'M1.1 revoke technical_admin'), 'super_admin revokes technical_admin');
select lives_ok(format('select public.manage_user_role(%L::uuid, %L, %L, %L)', (select user_id::text from pg_temp.m11_test_users where label = 'grant_target'), 'commercial_admin', 'revoke', 'M1.1 revoke commercial_admin'), 'super_admin revokes commercial_admin');
select lives_ok(format('select public.manage_user_role(%L::uuid, %L, %L, %L)', (select user_id::text from pg_temp.m11_test_users where label = 'grant_target'), 'support_admin', 'revoke', 'M1.1 revoke support_admin'), 'super_admin revokes support_admin');
select lives_ok(format('select public.manage_user_role(%L::uuid, %L, %L, %L)', (select user_id::text from pg_temp.m11_test_users where label = 'grant_target'), 'super_admin', 'revoke', 'M1.1 revoke super_admin'), 'super_admin revokes super_admin assigned to another user');

reset role;
select is(
  (select count(*)::integer from public.user_roles
   where user_id = (select user_id from pg_temp.m11_test_users where label = 'grant_target') and revoked_at is null),
  0, 'all six granted roles were revoked'
);
select is(
  (select count(*)::integer from public.role_change_events
   where actor_user_id in (select user_id from pg_temp.m11_test_users)
      or target_user_id in (select user_id from pg_temp.m11_test_users)),
  12, 'successful grant and revoke operations each create one fixture event'
);
select ok(
  not exists (
    select 1 from public.role_change_events
    where (actor_user_id in (select user_id from pg_temp.m11_test_users)
        or target_user_id in (select user_id from pg_temp.m11_test_users))
      and (actor_user_id <> (select user_id from pg_temp.m11_test_users where label = 'super_a')
        or target_user_id <> (select user_id from pg_temp.m11_test_users where label = 'grant_target')
        or role_code not in ('teacher','system_admin','technical_admin','commercial_admin','support_admin','super_admin')
        or action not in ('grant','revoke') or reason is null or btrim(reason) = '')
  ),
  'successful event rows record the actor, target, role, action, and reason'
);
set local role authenticated;

select throws_ok($$select public.manage_user_role(null, 'teacher', 'grant', 'null target')$$, '22004', 'Target user and role are required', 'null target is rejected');
select throws_ok(format('select public.manage_user_role(%L::uuid, %L, %L, %L)', (select user_id::text from pg_temp.m11_test_users where label = 'missing_target'), 'teacher', 'grant', 'missing target'), '23503', null, 'a generated but nonexistent target is rejected by the foreign key');
select throws_ok(format('select public.manage_user_role(%L::uuid, %L, %L, %L)', (select user_id::text from pg_temp.m11_test_users where label = 'grant_target'), 'not_a_role', 'grant', 'unknown role'), '22023', 'Unknown role', 'unknown role is rejected');
select throws_ok(format('select public.manage_user_role(%L::uuid, %L, %L, %L)', (select user_id::text from pg_temp.m11_test_users where label = 'grant_target'), 'teacher', 'promote', 'invalid action'), '22023', 'Action must be grant or revoke', 'invalid action is rejected');
select throws_ok(format('select public.manage_user_role(%L::uuid, %L, %L, %L)', (select user_id::text from pg_temp.m11_test_users where label = 'grant_target'), 'teacher', 'grant', '   '), '22023', 'A non-empty reason is required', 'empty reason is rejected');
select throws_ok(format('select public.manage_user_role(%L::uuid, %L, %L, %L)', (select user_id::text from pg_temp.m11_test_users where label = 'super_a'), 'super_admin', 'grant', 'self assignment'), '42501', 'Self-assignment of super_admin is forbidden', 'self-grant of super_admin is rejected');
reset role;
select is(
  (select count(*)::integer from public.role_change_events
   where actor_user_id in (select user_id from pg_temp.m11_test_users)
      or target_user_id in (select user_id from pg_temp.m11_test_users)),
  12, 'rejected validation operations add no fixture audit events'
);
set local role authenticated;
select set_config('request.jwt.claim.sub', (select user_id::text from pg_temp.m11_test_users where label = 'system'), true);
select throws_ok(format('select public.manage_user_role(%L::uuid, %L, %L, %L)', (select user_id::text from pg_temp.m11_test_users where label = 'grant_target'), 'teacher', 'grant', 'unauthorized matrix operation'), '42501', 'Not authorized to manage roles', 'system_admin cannot grant teacher');
select throws_ok(format('select public.manage_user_role(%L::uuid, %L, %L, %L)', (select user_id::text from pg_temp.m11_test_users where label = 'revoke_target'), 'teacher', 'revoke', 'unauthorized matrix operation'), '42501', 'Not authorized to manage roles', 'system_admin cannot revoke teacher');
select throws_ok(format('select public.manage_user_role(%L::uuid, %L, %L, %L)', (select user_id::text from pg_temp.m11_test_users where label = 'grant_target'), 'system_admin', 'grant', 'unauthorized matrix operation'), '42501', 'Not authorized to manage roles', 'system_admin cannot grant system_admin');
select throws_ok(format('select public.manage_user_role(%L::uuid, %L, %L, %L)', (select user_id::text from pg_temp.m11_test_users where label = 'revoke_target'), 'system_admin', 'revoke', 'unauthorized matrix operation'), '42501', 'Not authorized to manage roles', 'system_admin cannot revoke system_admin');
select throws_ok(format('select public.manage_user_role(%L::uuid, %L, %L, %L)', (select user_id::text from pg_temp.m11_test_users where label = 'grant_target'), 'technical_admin', 'grant', 'unauthorized matrix operation'), '42501', 'Not authorized to manage roles', 'system_admin cannot grant technical_admin');
select throws_ok(format('select public.manage_user_role(%L::uuid, %L, %L, %L)', (select user_id::text from pg_temp.m11_test_users where label = 'revoke_target'), 'technical_admin', 'revoke', 'unauthorized matrix operation'), '42501', 'Not authorized to manage roles', 'system_admin cannot revoke technical_admin');
select throws_ok(format('select public.manage_user_role(%L::uuid, %L, %L, %L)', (select user_id::text from pg_temp.m11_test_users where label = 'grant_target'), 'commercial_admin', 'grant', 'unauthorized matrix operation'), '42501', 'Not authorized to manage roles', 'system_admin cannot grant commercial_admin');
select throws_ok(format('select public.manage_user_role(%L::uuid, %L, %L, %L)', (select user_id::text from pg_temp.m11_test_users where label = 'revoke_target'), 'commercial_admin', 'revoke', 'unauthorized matrix operation'), '42501', 'Not authorized to manage roles', 'system_admin cannot revoke commercial_admin');
select throws_ok(format('select public.manage_user_role(%L::uuid, %L, %L, %L)', (select user_id::text from pg_temp.m11_test_users where label = 'grant_target'), 'support_admin', 'grant', 'unauthorized matrix operation'), '42501', 'Not authorized to manage roles', 'system_admin cannot grant support_admin');
select throws_ok(format('select public.manage_user_role(%L::uuid, %L, %L, %L)', (select user_id::text from pg_temp.m11_test_users where label = 'revoke_target'), 'support_admin', 'revoke', 'unauthorized matrix operation'), '42501', 'Not authorized to manage roles', 'system_admin cannot revoke support_admin');
select throws_ok(format('select public.manage_user_role(%L::uuid, %L, %L, %L)', (select user_id::text from pg_temp.m11_test_users where label = 'grant_target'), 'super_admin', 'grant', 'unauthorized matrix operation'), '42501', 'Not authorized to manage roles', 'system_admin cannot grant super_admin');
select throws_ok(format('select public.manage_user_role(%L::uuid, %L, %L, %L)', (select user_id::text from pg_temp.m11_test_users where label = 'revoke_target'), 'super_admin', 'revoke', 'unauthorized matrix operation'), '42501', 'Not authorized to manage roles', 'system_admin cannot revoke super_admin');

select set_config('request.jwt.claim.sub', (select user_id::text from pg_temp.m11_test_users where label = 'technical'), true);
select throws_ok(format('select public.manage_user_role(%L::uuid, %L, %L, %L)', (select user_id::text from pg_temp.m11_test_users where label = 'grant_target'), 'teacher', 'grant', 'unauthorized matrix operation'), '42501', 'Not authorized to manage roles', 'technical_admin cannot grant teacher');
select throws_ok(format('select public.manage_user_role(%L::uuid, %L, %L, %L)', (select user_id::text from pg_temp.m11_test_users where label = 'revoke_target'), 'teacher', 'revoke', 'unauthorized matrix operation'), '42501', 'Not authorized to manage roles', 'technical_admin cannot revoke teacher');
select throws_ok(format('select public.manage_user_role(%L::uuid, %L, %L, %L)', (select user_id::text from pg_temp.m11_test_users where label = 'grant_target'), 'system_admin', 'grant', 'unauthorized matrix operation'), '42501', 'Not authorized to manage roles', 'technical_admin cannot grant system_admin');
select throws_ok(format('select public.manage_user_role(%L::uuid, %L, %L, %L)', (select user_id::text from pg_temp.m11_test_users where label = 'revoke_target'), 'system_admin', 'revoke', 'unauthorized matrix operation'), '42501', 'Not authorized to manage roles', 'technical_admin cannot revoke system_admin');
select throws_ok(format('select public.manage_user_role(%L::uuid, %L, %L, %L)', (select user_id::text from pg_temp.m11_test_users where label = 'grant_target'), 'technical_admin', 'grant', 'unauthorized matrix operation'), '42501', 'Not authorized to manage roles', 'technical_admin cannot grant technical_admin');
select throws_ok(format('select public.manage_user_role(%L::uuid, %L, %L, %L)', (select user_id::text from pg_temp.m11_test_users where label = 'revoke_target'), 'technical_admin', 'revoke', 'unauthorized matrix operation'), '42501', 'Not authorized to manage roles', 'technical_admin cannot revoke technical_admin');
select throws_ok(format('select public.manage_user_role(%L::uuid, %L, %L, %L)', (select user_id::text from pg_temp.m11_test_users where label = 'grant_target'), 'commercial_admin', 'grant', 'unauthorized matrix operation'), '42501', 'Not authorized to manage roles', 'technical_admin cannot grant commercial_admin');
select throws_ok(format('select public.manage_user_role(%L::uuid, %L, %L, %L)', (select user_id::text from pg_temp.m11_test_users where label = 'revoke_target'), 'commercial_admin', 'revoke', 'unauthorized matrix operation'), '42501', 'Not authorized to manage roles', 'technical_admin cannot revoke commercial_admin');
select throws_ok(format('select public.manage_user_role(%L::uuid, %L, %L, %L)', (select user_id::text from pg_temp.m11_test_users where label = 'grant_target'), 'support_admin', 'grant', 'unauthorized matrix operation'), '42501', 'Not authorized to manage roles', 'technical_admin cannot grant support_admin');
select throws_ok(format('select public.manage_user_role(%L::uuid, %L, %L, %L)', (select user_id::text from pg_temp.m11_test_users where label = 'revoke_target'), 'support_admin', 'revoke', 'unauthorized matrix operation'), '42501', 'Not authorized to manage roles', 'technical_admin cannot revoke support_admin');
select throws_ok(format('select public.manage_user_role(%L::uuid, %L, %L, %L)', (select user_id::text from pg_temp.m11_test_users where label = 'grant_target'), 'super_admin', 'grant', 'unauthorized matrix operation'), '42501', 'Not authorized to manage roles', 'technical_admin cannot grant super_admin');
select throws_ok(format('select public.manage_user_role(%L::uuid, %L, %L, %L)', (select user_id::text from pg_temp.m11_test_users where label = 'revoke_target'), 'super_admin', 'revoke', 'unauthorized matrix operation'), '42501', 'Not authorized to manage roles', 'technical_admin cannot revoke super_admin');

select set_config('request.jwt.claim.sub', (select user_id::text from pg_temp.m11_test_users where label = 'commercial'), true);
select throws_ok(format('select public.manage_user_role(%L::uuid, %L, %L, %L)', (select user_id::text from pg_temp.m11_test_users where label = 'grant_target'), 'teacher', 'grant', 'unauthorized matrix operation'), '42501', 'Not authorized to manage roles', 'commercial_admin cannot grant teacher');
select throws_ok(format('select public.manage_user_role(%L::uuid, %L, %L, %L)', (select user_id::text from pg_temp.m11_test_users where label = 'revoke_target'), 'teacher', 'revoke', 'unauthorized matrix operation'), '42501', 'Not authorized to manage roles', 'commercial_admin cannot revoke teacher');
select throws_ok(format('select public.manage_user_role(%L::uuid, %L, %L, %L)', (select user_id::text from pg_temp.m11_test_users where label = 'grant_target'), 'system_admin', 'grant', 'unauthorized matrix operation'), '42501', 'Not authorized to manage roles', 'commercial_admin cannot grant system_admin');
select throws_ok(format('select public.manage_user_role(%L::uuid, %L, %L, %L)', (select user_id::text from pg_temp.m11_test_users where label = 'revoke_target'), 'system_admin', 'revoke', 'unauthorized matrix operation'), '42501', 'Not authorized to manage roles', 'commercial_admin cannot revoke system_admin');
select throws_ok(format('select public.manage_user_role(%L::uuid, %L, %L, %L)', (select user_id::text from pg_temp.m11_test_users where label = 'grant_target'), 'technical_admin', 'grant', 'unauthorized matrix operation'), '42501', 'Not authorized to manage roles', 'commercial_admin cannot grant technical_admin');
select throws_ok(format('select public.manage_user_role(%L::uuid, %L, %L, %L)', (select user_id::text from pg_temp.m11_test_users where label = 'revoke_target'), 'technical_admin', 'revoke', 'unauthorized matrix operation'), '42501', 'Not authorized to manage roles', 'commercial_admin cannot revoke technical_admin');
select throws_ok(format('select public.manage_user_role(%L::uuid, %L, %L, %L)', (select user_id::text from pg_temp.m11_test_users where label = 'grant_target'), 'commercial_admin', 'grant', 'unauthorized matrix operation'), '42501', 'Not authorized to manage roles', 'commercial_admin cannot grant commercial_admin');
select throws_ok(format('select public.manage_user_role(%L::uuid, %L, %L, %L)', (select user_id::text from pg_temp.m11_test_users where label = 'revoke_target'), 'commercial_admin', 'revoke', 'unauthorized matrix operation'), '42501', 'Not authorized to manage roles', 'commercial_admin cannot revoke commercial_admin');
select throws_ok(format('select public.manage_user_role(%L::uuid, %L, %L, %L)', (select user_id::text from pg_temp.m11_test_users where label = 'grant_target'), 'support_admin', 'grant', 'unauthorized matrix operation'), '42501', 'Not authorized to manage roles', 'commercial_admin cannot grant support_admin');
select throws_ok(format('select public.manage_user_role(%L::uuid, %L, %L, %L)', (select user_id::text from pg_temp.m11_test_users where label = 'revoke_target'), 'support_admin', 'revoke', 'unauthorized matrix operation'), '42501', 'Not authorized to manage roles', 'commercial_admin cannot revoke support_admin');
select throws_ok(format('select public.manage_user_role(%L::uuid, %L, %L, %L)', (select user_id::text from pg_temp.m11_test_users where label = 'grant_target'), 'super_admin', 'grant', 'unauthorized matrix operation'), '42501', 'Not authorized to manage roles', 'commercial_admin cannot grant super_admin');
select throws_ok(format('select public.manage_user_role(%L::uuid, %L, %L, %L)', (select user_id::text from pg_temp.m11_test_users where label = 'revoke_target'), 'super_admin', 'revoke', 'unauthorized matrix operation'), '42501', 'Not authorized to manage roles', 'commercial_admin cannot revoke super_admin');

select set_config('request.jwt.claim.sub', (select user_id::text from pg_temp.m11_test_users where label = 'support'), true);
select throws_ok(format('select public.manage_user_role(%L::uuid, %L, %L, %L)', (select user_id::text from pg_temp.m11_test_users where label = 'grant_target'), 'teacher', 'grant', 'unauthorized matrix operation'), '42501', 'Not authorized to manage roles', 'support_admin cannot grant teacher');
select throws_ok(format('select public.manage_user_role(%L::uuid, %L, %L, %L)', (select user_id::text from pg_temp.m11_test_users where label = 'revoke_target'), 'teacher', 'revoke', 'unauthorized matrix operation'), '42501', 'Not authorized to manage roles', 'support_admin cannot revoke teacher');
select throws_ok(format('select public.manage_user_role(%L::uuid, %L, %L, %L)', (select user_id::text from pg_temp.m11_test_users where label = 'grant_target'), 'system_admin', 'grant', 'unauthorized matrix operation'), '42501', 'Not authorized to manage roles', 'support_admin cannot grant system_admin');
select throws_ok(format('select public.manage_user_role(%L::uuid, %L, %L, %L)', (select user_id::text from pg_temp.m11_test_users where label = 'revoke_target'), 'system_admin', 'revoke', 'unauthorized matrix operation'), '42501', 'Not authorized to manage roles', 'support_admin cannot revoke system_admin');
select throws_ok(format('select public.manage_user_role(%L::uuid, %L, %L, %L)', (select user_id::text from pg_temp.m11_test_users where label = 'grant_target'), 'technical_admin', 'grant', 'unauthorized matrix operation'), '42501', 'Not authorized to manage roles', 'support_admin cannot grant technical_admin');
select throws_ok(format('select public.manage_user_role(%L::uuid, %L, %L, %L)', (select user_id::text from pg_temp.m11_test_users where label = 'revoke_target'), 'technical_admin', 'revoke', 'unauthorized matrix operation'), '42501', 'Not authorized to manage roles', 'support_admin cannot revoke technical_admin');
select throws_ok(format('select public.manage_user_role(%L::uuid, %L, %L, %L)', (select user_id::text from pg_temp.m11_test_users where label = 'grant_target'), 'commercial_admin', 'grant', 'unauthorized matrix operation'), '42501', 'Not authorized to manage roles', 'support_admin cannot grant commercial_admin');
select throws_ok(format('select public.manage_user_role(%L::uuid, %L, %L, %L)', (select user_id::text from pg_temp.m11_test_users where label = 'revoke_target'), 'commercial_admin', 'revoke', 'unauthorized matrix operation'), '42501', 'Not authorized to manage roles', 'support_admin cannot revoke commercial_admin');
select throws_ok(format('select public.manage_user_role(%L::uuid, %L, %L, %L)', (select user_id::text from pg_temp.m11_test_users where label = 'grant_target'), 'support_admin', 'grant', 'unauthorized matrix operation'), '42501', 'Not authorized to manage roles', 'support_admin cannot grant support_admin');
select throws_ok(format('select public.manage_user_role(%L::uuid, %L, %L, %L)', (select user_id::text from pg_temp.m11_test_users where label = 'revoke_target'), 'support_admin', 'revoke', 'unauthorized matrix operation'), '42501', 'Not authorized to manage roles', 'support_admin cannot revoke support_admin');
select throws_ok(format('select public.manage_user_role(%L::uuid, %L, %L, %L)', (select user_id::text from pg_temp.m11_test_users where label = 'grant_target'), 'super_admin', 'grant', 'unauthorized matrix operation'), '42501', 'Not authorized to manage roles', 'support_admin cannot grant super_admin');
select throws_ok(format('select public.manage_user_role(%L::uuid, %L, %L, %L)', (select user_id::text from pg_temp.m11_test_users where label = 'revoke_target'), 'super_admin', 'revoke', 'unauthorized matrix operation'), '42501', 'Not authorized to manage roles', 'support_admin cannot revoke super_admin');

select set_config('request.jwt.claim.sub', (select user_id::text from pg_temp.m11_test_users where label = 'teacher'), true);
select throws_ok(format('select public.manage_user_role(%L::uuid, %L, %L, %L)', (select user_id::text from pg_temp.m11_test_users where label = 'grant_target'), 'teacher', 'grant', 'unauthorized matrix operation'), '42501', 'Not authorized to manage roles', 'teacher cannot grant teacher');
select throws_ok(format('select public.manage_user_role(%L::uuid, %L, %L, %L)', (select user_id::text from pg_temp.m11_test_users where label = 'revoke_target'), 'teacher', 'revoke', 'unauthorized matrix operation'), '42501', 'Not authorized to manage roles', 'teacher cannot revoke teacher');
select throws_ok(format('select public.manage_user_role(%L::uuid, %L, %L, %L)', (select user_id::text from pg_temp.m11_test_users where label = 'grant_target'), 'system_admin', 'grant', 'unauthorized matrix operation'), '42501', 'Not authorized to manage roles', 'teacher cannot grant system_admin');
select throws_ok(format('select public.manage_user_role(%L::uuid, %L, %L, %L)', (select user_id::text from pg_temp.m11_test_users where label = 'revoke_target'), 'system_admin', 'revoke', 'unauthorized matrix operation'), '42501', 'Not authorized to manage roles', 'teacher cannot revoke system_admin');
select throws_ok(format('select public.manage_user_role(%L::uuid, %L, %L, %L)', (select user_id::text from pg_temp.m11_test_users where label = 'grant_target'), 'technical_admin', 'grant', 'unauthorized matrix operation'), '42501', 'Not authorized to manage roles', 'teacher cannot grant technical_admin');
select throws_ok(format('select public.manage_user_role(%L::uuid, %L, %L, %L)', (select user_id::text from pg_temp.m11_test_users where label = 'revoke_target'), 'technical_admin', 'revoke', 'unauthorized matrix operation'), '42501', 'Not authorized to manage roles', 'teacher cannot revoke technical_admin');
select throws_ok(format('select public.manage_user_role(%L::uuid, %L, %L, %L)', (select user_id::text from pg_temp.m11_test_users where label = 'grant_target'), 'commercial_admin', 'grant', 'unauthorized matrix operation'), '42501', 'Not authorized to manage roles', 'teacher cannot grant commercial_admin');
select throws_ok(format('select public.manage_user_role(%L::uuid, %L, %L, %L)', (select user_id::text from pg_temp.m11_test_users where label = 'revoke_target'), 'commercial_admin', 'revoke', 'unauthorized matrix operation'), '42501', 'Not authorized to manage roles', 'teacher cannot revoke commercial_admin');
select throws_ok(format('select public.manage_user_role(%L::uuid, %L, %L, %L)', (select user_id::text from pg_temp.m11_test_users where label = 'grant_target'), 'support_admin', 'grant', 'unauthorized matrix operation'), '42501', 'Not authorized to manage roles', 'teacher cannot grant support_admin');
select throws_ok(format('select public.manage_user_role(%L::uuid, %L, %L, %L)', (select user_id::text from pg_temp.m11_test_users where label = 'revoke_target'), 'support_admin', 'revoke', 'unauthorized matrix operation'), '42501', 'Not authorized to manage roles', 'teacher cannot revoke support_admin');
select throws_ok(format('select public.manage_user_role(%L::uuid, %L, %L, %L)', (select user_id::text from pg_temp.m11_test_users where label = 'grant_target'), 'super_admin', 'grant', 'unauthorized matrix operation'), '42501', 'Not authorized to manage roles', 'teacher cannot grant super_admin');
select throws_ok(format('select public.manage_user_role(%L::uuid, %L, %L, %L)', (select user_id::text from pg_temp.m11_test_users where label = 'revoke_target'), 'super_admin', 'revoke', 'unauthorized matrix operation'), '42501', 'Not authorized to manage roles', 'teacher cannot revoke super_admin');
reset role;
select is(
  (select count(*)::integer from public.user_roles
   where user_id = (select user_id from pg_temp.m11_test_users where label = 'grant_target') and revoked_at is null),
  0, 'unauthorized grants leave the grant target unchanged'
);
select is(
  (select count(*)::integer from public.user_roles
   where user_id = (select user_id from pg_temp.m11_test_users where label = 'revoke_target') and revoked_at is null),
  6, 'unauthorized revocations leave all six revoke-target roles active'
);
select is(
  (select count(*)::integer from public.role_change_events
   where actor_user_id in (select user_id from pg_temp.m11_test_users)
      or target_user_id in (select user_id from pg_temp.m11_test_users)),
  12, 'unauthorized role operations add no fixture audit events'
);
set local role authenticated;

select set_config('request.jwt.claim.sub', '', true);
select throws_ok(format('select public.manage_user_role(%L::uuid, %L, %L, %L)', (select user_id::text from pg_temp.m11_test_users where label = 'grant_target'), 'teacher', 'grant', 'no authenticated user'), '42501', 'Authentication required', 'unauthenticated grant is rejected');
select throws_ok(format('select public.manage_user_role(%L::uuid, %L, %L, %L)', (select user_id::text from pg_temp.m11_test_users where label = 'revoke_target'), 'teacher', 'revoke', 'no authenticated user'), '42501', 'Authentication required', 'unauthenticated revoke is rejected');

reset role;
select is(has_function_privilege('anon', 'public.manage_user_role(uuid,text,text,text)'::regprocedure, 'EXECUTE'), false, 'anon has no execute privilege');
select is(has_function_privilege('service_role', 'public.manage_user_role(uuid,text,text,text)'::regprocedure, 'EXECUTE'), false, 'service_role has no execute privilege');

set local role authenticated;
select set_config('request.jwt.claim.sub', (select user_id::text from pg_temp.m11_test_users where label = 'super_a'), true);
select lives_ok(format('select public.manage_user_role(%L::uuid, %L, %L, %L)', (select user_id::text from pg_temp.m11_test_users where label = 'super_b'), 'super_admin', 'revoke', 'retain two governors'), 'super_admin may revoke one while three other fixture super_admins are active');
select lives_ok(format('select public.manage_user_role(%L::uuid, %L, %L, %L)', (select user_id::text from pg_temp.m11_test_users where label = 'super_c'), 'super_admin', 'revoke', 'retain one governor'), 'super_admin may revoke another while two fixture super_admins are active');
select lives_ok(format('select public.manage_user_role(%L::uuid, %L, %L, %L)', (select user_id::text from pg_temp.m11_test_users where label = 'revoke_target'), 'super_admin', 'revoke', 'leave only super_a'), 'super_admin may revoke revoke_target while super_a remains');
select throws_ok(format('select public.manage_user_role(%L::uuid, %L, %L, %L)', (select user_id::text from pg_temp.m11_test_users where label = 'super_a'), 'super_admin', 'revoke', 'remove last governor'), '23514', 'At least one super_admin must remain active', 'last active super_admin cannot be revoked');

reset role;
select ok(
  (select count(*)::integer from public.user_roles
   where role_code = 'super_admin' and revoked_at is null
     and user_id in (select user_id from pg_temp.m11_test_users)) = 1
  and exists (
    select 1 from public.user_roles
    where user_id = (select user_id from pg_temp.m11_test_users where label = 'super_a')
      and role_code = 'super_admin' and revoked_at is null
  ), 'exactly one fixture super_admin remains and it is super_a'
);
select is(
  (select count(*)::integer from public.role_change_events
   where actor_user_id in (select user_id from pg_temp.m11_test_users)
      or target_user_id in (select user_id from pg_temp.m11_test_users)),
  15, 'three successful administrator revocations add events; the refused final revocation adds none'
);
select ok(exists (
  select 1 from public.role_change_events
  where actor_user_id = (select user_id from pg_temp.m11_test_users where label = 'super_a')
    and target_user_id = (select user_id from pg_temp.m11_test_users where label = 'revoke_target')
    and role_code = 'super_admin' and action = 'revoke'
    and reason = 'leave only super_a'
), 'successful revoke_target super_admin revocation is fully audited');

select * from finish();
rollback;

