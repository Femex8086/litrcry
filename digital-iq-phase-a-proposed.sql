-- =====================================================================
-- DIGITAL IQ 2026 - PROPOSED MIGRATION  (B1-B5 + first-admin setup)
--
--   *** STATUS: NOT EXECUTED.   NOT APPROVED. ***
--
-- Target : Supabase project "computerlit" (confirmed empty; Postgres 17).
-- Basis  : PROMPT.md Sections 1-18 (Section 18 overrides earlier text).
-- Rules  : No secrets, no users created, no settings changed by this file.
--          Written without running it: syntax errors are possible.
--          Review everything, then approve explicitly before it is applied.
--
-- Order  : B1 lockdown -> B2 tables -> B3 constraints/triggers
--          -> B4 privileged functions -> B5 grants + RLS
--          -> B6 first admin (separate, manual, runs only after approval)
-- =====================================================================


-- =====================================================================
-- B1. LOCKDOWN
-- Purpose: create a schema that the public API roles cannot see, and make
-- sure NEW tables in "public" are not automatically readable/writable by
-- the browser roles (anon / authenticated).
-- =====================================================================
create schema if not exists private;
revoke all on schema private from public, anon, authenticated;
grant usage on schema private to service_role;

-- Future tables/sequences created by this role in "public" start with no
-- access for browser roles. (Applies to the role running this migration.)
alter default privileges in schema public revoke all on tables from anon, authenticated;
alter default privileges in schema public revoke all on sequences from anon, authenticated;


-- =====================================================================
-- B2. TABLES
-- Purpose: participants, activities, registrations, Treasure Hunt teams,
-- payments, coverage reservations, allocations, admin list, audit trail,
-- identity-conflict review queue, UTR-reuse log, and rate-limit counters.
-- All money is whole rupees (integer).
-- =====================================================================

-- Event settings: a single row (id is always true).
create table public.event_settings (
  id                    boolean primary key default true check (id),
  event_name            text        not null default 'DIGITAL IQ 2026',
  event_starts_at       timestamptz not null default timestamptz '2026-12-02 13:30:00+05:30',
  registration_enabled  boolean     not null default true,
  registration_deadline timestamptz not null default timestamptz '2026-12-02 13:30:00+05:30',
  fee_amount            integer     not null default 50 check (fee_amount > 0),  -- Rs per student
  updated_at            timestamptz not null default now(),
  updated_by            uuid references auth.users(id)
);
insert into public.event_settings default values;

create table public.activities (
  id   smallint generated always as identity primary key,
  code text not null unique,
  name text not null
);
insert into public.activities (code, name) values
  ('game',  '3D Game Challenge'),
  ('hunt',  'Digital Treasure Hunt'),
  ('react', 'Reaction Master');

-- Identity = normalized mobile (10 digits, starts 6-9). Name is stored with a
-- normalized copy (trim, collapse spaces, lower-case) used only to compare.
-- admission_number is NOT part of this design.
create table public.participants (
  id             uuid primary key default gen_random_uuid(),
  full_name      text not null check (btrim(full_name) <> ''),
  full_name_norm text generated always as
                   (lower(regexp_replace(btrim(full_name), '\s+', ' ', 'g'))) stored,
  mobile         text not null check (mobile ~ '^[6-9][0-9]{9}$'),
  created_at     timestamptz not null default now(),
  constraint participants_mobile_key unique (mobile)
);

create table public.registrations (
  id             uuid primary key default gen_random_uuid(),
  participant_id uuid not null unique references public.participants(id),
  status         text not null default 'registered',
  created_at     timestamptz not null default now()
);

create table public.registration_activities (
  registration_id uuid     not null references public.registrations(id) on delete cascade,
  activity_id     smallint not null references public.activities(id),
  primary key (registration_id, activity_id)
);

create table public.treasure_hunt_teams (
  id                    uuid primary key default gen_random_uuid(),
  name                  text not null check (btrim(name) <> ''),
  leader_participant_id uuid not null references public.participants(id),
  status                text not null default 'active',
  created_at            timestamptz not null default now()
);

-- participant_id is UNIQUE: a student can be in only one team.
create table public.team_members (
  team_id        uuid not null references public.treasure_hunt_teams(id) on delete restrict,
  participant_id uuid not null unique references public.participants(id),
  primary key (team_id, participant_id)
);

-- A payment record. Amounts are snapshots and cannot change later (B3).
-- utr_norm is normalized and format-checked in server code (provider rules are
-- configurable there); the database enforces uniqueness.
create table public.payments (
  id                   uuid primary key default gen_random_uuid(),
  payer_participant_id uuid not null references public.participants(id),
  team_id              uuid references public.treasure_hunt_teams(id),
  expected_amount      integer not null check (expected_amount > 0),
  fee_snapshot         integer not null check (fee_snapshot > 0),
  utr_norm             text    not null check (btrim(utr_norm) <> ''),
  status               text    not null default 'pending'
                         check (status in ('pending','verified','rejected')),
  amount_received      integer,
  reject_reason        text,
  submitted_at         timestamptz not null default now(),
  decided_at           timestamptz,
  decided_by           uuid references auth.users(id),
  constraint payments_utr_key unique (utr_norm),
  constraint payments_verified_ok check (status <> 'verified' or
    (amount_received = expected_amount and decided_by is not null and decided_at is not null)),
  constraint payments_rejected_ok check (status <> 'rejected' or
    (btrim(coalesce(reject_reason,'')) <> '' and decided_by is not null and decided_at is not null))
);

-- Coverage claims ("pending reservations"). A claim is active until released
-- (on rejection). At most ONE active claim per participant, so nobody can be
-- charged twice or claimed by two payments at once.
create table public.payment_reservations (
  payment_id     uuid    not null references public.payments(id),
  participant_id uuid    not null references public.participants(id),
  amount         integer not null check (amount > 0),
  released_at    timestamptz,
  primary key (payment_id, participant_id)
);
create unique index one_active_claim_per_participant
  on public.payment_reservations (participant_id) where released_at is null;

-- Created only by admin verification (B3 + B4). One allocation per participant.
create table public.payment_allocations (
  id             uuid primary key default gen_random_uuid(),
  payment_id     uuid    not null references public.payments(id),
  participant_id uuid    not null references public.participants(id),
  amount         integer not null check (amount > 0),
  created_at     timestamptz not null default now(),
  constraint alloc_once_per_payment    unique (payment_id, participant_id),
  constraint alloc_one_per_participant unique (participant_id)
);

-- Who counts as an admin. Authentication itself lives in Supabase Auth.
create table public.admin_profiles (
  user_id uuid primary key references auth.users(id),
  role    text not null default 'admin'
);

-- Audit trail. Keep IDs and non-personal details only (no names, mobiles, UTRs).
create table public.audit_log (
  id        bigint generated always as identity primary key,
  at        timestamptz not null default now(),
  actor     uuid,
  action    text not null,
  entity    text not null,
  entity_id text,
  details   jsonb
);

-- Admin review queue for name mismatches / blocked team additions (Section 18.4).
-- The internal reason is visible to admins only; the public sees one generic message.
create table public.identity_conflicts (
  id             bigint generated always as identity primary key,
  at             timestamptz not null default now(),
  kind           text not null check (kind in ('name_mismatch','already_in_team','other')),
  context        text not null check (context in ('lookup','team_member_add')),
  participant_id uuid references public.participants(id),  -- existing record involved
  submitted_name text,                                      -- as typed (admin-only)
  status         text not null default 'open' check (status in ('open','resolved')),
  resolved_by    uuid references auth.users(id),
  resolved_at    timestamptz
);

-- Duplicate UTR attempts for admin review. Stores a server-computed HMAC, never the UTR.
create table public.utr_reuse_attempts (
  id                  bigint generated always as identity primary key,
  at                  timestamptz not null default now(),
  utr_hmac            text not null,
  existing_payment_id uuid references public.payments(id),
  attempted_by        uuid references public.participants(id)
);

-- Rate-limit counters (private schema: unreachable from the browser).
-- key_hash must be an HMAC-SHA256 made in the Cloudflare Function; the secret
-- is never stored in the database or in source control.
create table private.rate_limits (
  key_hash     text        not null,
  bucket       text        not null,
  window_start timestamptz not null,
  hits         integer     not null default 0,
  primary key (key_hash, bucket, window_start)
);


-- =====================================================================
-- B3. CONSTRAINTS AND TRIGGERS
-- Purpose: enforce the business rules inside the database so that no
-- application bug or direct call can break them.
-- =====================================================================

-- 3a. Registration deadline / switch (Section 17.7 and 18.6).
-- Blocks NEW registrations, activity picks, teams and payments at or after
-- the deadline, or when registration is disabled. Extending the deadline is
-- an explicit change to event_settings (audited in 3b).
create function private.enforce_registration_open() returns trigger
language plpgsql security definer set search_path = '' as $$
declare s public.event_settings%rowtype;
begin
  select * into s from public.event_settings where id;
  if not found or not s.registration_enabled or now() >= s.registration_deadline then
    raise exception 'REGISTRATION_CLOSED' using errcode = 'P0001';
  end if;
  return new;
end $$;

create trigger open_check before insert on public.participants
  for each row execute function private.enforce_registration_open();
create trigger open_check before insert on public.registrations
  for each row execute function private.enforce_registration_open();
create trigger open_check before insert on public.registration_activities
  for each row execute function private.enforce_registration_open();
create trigger open_check before insert on public.treasure_hunt_teams
  for each row execute function private.enforce_registration_open();
create trigger open_check before insert on public.payments
  for each row execute function private.enforce_registration_open();

-- 3b. Audit changes to the deadline, fee and on/off switch (Section 18.6).
create function private.audit_settings_change() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  new.updated_at := now();
  insert into public.audit_log (actor, action, entity, entity_id, details)
  values (new.updated_by, 'settings_changed', 'event_settings', 'main',
    jsonb_build_object(
      'old_deadline', old.registration_deadline, 'new_deadline', new.registration_deadline,
      'old_fee', old.fee_amount, 'new_fee', new.fee_amount,
      'old_enabled', old.registration_enabled, 'new_enabled', new.registration_enabled));
  return new;
end $$;
create trigger settings_audit before update on public.event_settings
  for each row execute function private.audit_settings_change();

-- 3c. Exactly two members per team, and the leader must be one of them.
-- DEFERRED to commit time, so the team and both members can be inserted in
-- one transaction. (A plain CHECK cannot count child rows.)
create function private.assert_team_two_members() returns trigger
language plpgsql security definer set search_path = '' as $$
declare t uuid; n int;
begin
  if tg_table_name = 'treasure_hunt_teams' then t := coalesce(new.id, old.id);
  else t := coalesce(new.team_id, old.team_id); end if;
  if not exists (select 1 from public.treasure_hunt_teams where id = t) then return null; end if;
  select count(*) into n from public.team_members where team_id = t;
  if n <> 2 then raise exception 'TEAM_MUST_HAVE_TWO_MEMBERS' using errcode = '23514'; end if;
  if not exists (select 1 from public.team_members m
                 join public.treasure_hunt_teams h
                   on h.id = m.team_id and h.leader_participant_id = m.participant_id
                 where m.team_id = t) then
    raise exception 'LEADER_MUST_BE_A_MEMBER' using errcode = '23514';
  end if;
  return null;
end $$;
create constraint trigger team_two_members_on_members
  after insert or update or delete on public.team_members
  deferrable initially deferred for each row execute function private.assert_team_two_members();
create constraint trigger team_two_members_on_teams
  after insert or update on public.treasure_hunt_teams
  deferrable initially deferred for each row execute function private.assert_team_two_members();

-- 3d. A payment's amounts, UTR, payer and team never change, and a decided
-- payment never changes status again.
create function private.payments_immutable() returns trigger
language plpgsql set search_path = '' as $$
begin
  if new.expected_amount <> old.expected_amount or new.fee_snapshot <> old.fee_snapshot
     or new.utr_norm <> old.utr_norm or new.payer_participant_id <> old.payer_participant_id
     or new.team_id is distinct from old.team_id then
    raise exception 'PAYMENT_RECORD_IMMUTABLE' using errcode = '23514';
  end if;
  if old.status <> 'pending' then
    raise exception 'PAYMENT_ALREADY_DECIDED' using errcode = '40001';
  end if;
  return new;
end $$;
create trigger payments_immutable_trg before update on public.payments
  for each row execute function private.payments_immutable();

-- 3e. Reservations must add up exactly to the payment's expected amount.
-- (Released reservations keep their amount, so the total stays constant.)
create function private.assert_reservation_total() returns trigger
language plpgsql security definer set search_path = '' as $$
declare p uuid; e int; s int;
begin
  if tg_table_name = 'payments' then p := new.id; else p := coalesce(new.payment_id, old.payment_id); end if;
  select expected_amount into e from public.payments where id = p;
  if e is null then return null; end if;
  select coalesce(sum(amount), 0) into s from public.payment_reservations where payment_id = p;
  if s <> e then raise exception 'RESERVATIONS_MUST_EQUAL_EXPECTED_AMOUNT' using errcode = '23514'; end if;
  return null;
end $$;
create constraint trigger reservation_total_on_payments
  after insert on public.payments
  deferrable initially deferred for each row execute function private.assert_reservation_total();
create constraint trigger reservation_total_on_reservations
  after insert or update or delete on public.payment_reservations
  deferrable initially deferred for each row execute function private.assert_reservation_total();

-- 3f. Allocations: (1) may only be inserted inside an authorized verification
-- (verify_payment sets a transaction-local flag), (2) total never exceeds the
-- payment, (3) only for a verified payment.
create function private.alloc_authorized() returns trigger
language plpgsql set search_path = '' as $$
begin
  if coalesce(current_setting('app.verifying_payment', true), '') <> new.payment_id::text then
    raise exception 'ALLOCATION_NOT_AUTHORIZED' using errcode = '42501';
  end if;
  return new;
end $$;
create trigger alloc_authorized_trg before insert on public.payment_allocations
  for each row execute function private.alloc_authorized();

create function private.assert_allocation_cap() returns trigger
language plpgsql security definer set search_path = '' as $$
declare p uuid := coalesce(new.payment_id, old.payment_id); e int; st text; s int;
begin
  select expected_amount, status into e, st from public.payments where id = p;
  select coalesce(sum(amount), 0) into s from public.payment_allocations where payment_id = p;
  if s > e then raise exception 'ALLOCATION_EXCEEDS_PAYMENT' using errcode = '23514'; end if;
  if s > 0 and st <> 'verified' then
    raise exception 'ALLOCATION_REQUIRES_VERIFIED_PAYMENT' using errcode = '23514';
  end if;
  return null;
end $$;
create constraint trigger alloc_cap_trg
  after insert or update or delete on public.payment_allocations
  deferrable initially deferred for each row execute function private.assert_allocation_cap();


-- =====================================================================
-- B4. PRIVILEGED FUNCTIONS  (callable by service_role only, see B5)
-- Purpose: helpers plus the two admin decisions, done as single transactions.
-- The Cloudflare Function must verify the admin's login (JWT) and pass the
-- admin's user id; these functions re-check it against admin_profiles.
-- NOT WRITTEN YET (later phase): the registration function that calculates
-- the fee and creates participants, teams, payments and reservations.
-- =====================================================================

create function private.normalize_mobile(p text) returns text
language sql immutable set search_path = '' as $$
  select case when regexp_replace(coalesce(p, ''), '\s+', '', 'g') ~ '^(\+91)?[6-9][0-9]{9}$'
              then right(regexp_replace(p, '\s+', '', 'g'), 10) end
$$;

create function private.assert_admin(p_user uuid) returns void
language plpgsql security definer set search_path = '' as $$
begin
  if p_user is null or not exists (select 1 from public.admin_profiles where user_id = p_user) then
    raise exception 'NOT_ADMIN' using errcode = '42501';
  end if;
end $$;

-- Atomic fixed-window counter. Returns true while the caller is within the limit.
-- Suggested limits (configurable in the server, Section 18.1):
--   per mobile-HMAC: 5 lookups / 900 s;  per IP-HMAC: 300 lookups / 900 s and 100 registrations / 900 s.
create function private.rate_limit_hit(p_key text, p_bucket text, p_limit int, p_window_seconds int)
returns boolean language plpgsql security definer set search_path = '' as $$
declare ws timestamptz := to_timestamp(floor(extract(epoch from now()) / p_window_seconds) * p_window_seconds);
        c int;
begin
  insert into private.rate_limits (key_hash, bucket, window_start, hits)
  values (p_key, p_bucket, ws, 1)
  on conflict (key_hash, bucket, window_start)
  do update set hits = private.rate_limits.hits + 1
  returning hits into c;
  return c <= p_limit;
end $$;

create function private.rate_limit_cleanup() returns void
language sql security definer set search_path = '' as $$
  delete from private.rate_limits where window_start < now() - interval '1 day'
$$;

-- Verify: locks the payment row, so two admins cannot both decide it. Exact
-- amount only. Creates all allocations once, inside this transaction.
create function private.verify_payment(p_payment uuid, p_admin uuid, p_amount_received int)
returns void language plpgsql security definer set search_path = '' as $$
declare pay public.payments%rowtype; total int;
begin
  perform private.assert_admin(p_admin);
  select * into pay from public.payments where id = p_payment for update;
  if not found then raise exception 'PAYMENT_NOT_FOUND'; end if;
  if pay.status <> 'pending' then
    raise exception 'PAYMENT_ALREADY_DECIDED' using errcode = '40001';   -- conflict: refresh
  end if;
  if p_amount_received is distinct from pay.expected_amount then
    raise exception 'AMOUNT_MISMATCH_REJECT_INSTEAD' using errcode = '22023';  -- no partial verification
  end if;
  perform set_config('app.verifying_payment', p_payment::text, true);      -- authorizes allocations
  insert into public.payment_allocations (payment_id, participant_id, amount)
    select payment_id, participant_id, amount
    from public.payment_reservations where payment_id = p_payment and released_at is null;
  select coalesce(sum(amount), 0) into total from public.payment_allocations where payment_id = p_payment;
  if total <> pay.expected_amount then raise exception 'ALLOCATION_TOTAL_MISMATCH'; end if;
  update public.payments
     set status = 'verified', amount_received = p_amount_received,
         decided_by = p_admin, decided_at = now()
   where id = p_payment;
  insert into public.audit_log (actor, action, entity, entity_id)
  values (p_admin, 'payment_verified', 'payment', p_payment::text);
end $$;

-- Reject: releases the reservations (participants become payable again), keeps
-- the team, participants and the rejected payment for audit.
create function private.reject_payment(p_payment uuid, p_admin uuid, p_reason text)
returns void language plpgsql security definer set search_path = '' as $$
declare st text;
begin
  perform private.assert_admin(p_admin);
  if btrim(coalesce(p_reason, '')) = '' then raise exception 'REASON_REQUIRED' using errcode = '22023'; end if;
  select status into st from public.payments where id = p_payment for update;
  if st is null then raise exception 'PAYMENT_NOT_FOUND'; end if;
  if st <> 'pending' then raise exception 'PAYMENT_ALREADY_DECIDED' using errcode = '40001'; end if;
  update public.payment_reservations set released_at = now()
   where payment_id = p_payment and released_at is null;
  update public.payments
     set status = 'rejected', reject_reason = p_reason, decided_by = p_admin, decided_at = now()
   where id = p_payment;
  insert into public.audit_log (actor, action, entity, entity_id)
  values (p_admin, 'payment_rejected', 'payment', p_payment::text);
end $$;


-- =====================================================================
-- B5. GRANTS AND ROW LEVEL SECURITY
-- Purpose: browsers get no write access anywhere; signed-in admins get
-- READ-ONLY access; everything else goes through the server using service_role.
-- =====================================================================

-- Functions: nobody but service_role may run them.
revoke execute on all functions in schema private from public, anon, authenticated;
grant  execute on all functions in schema private to service_role;

-- Tables: remove browser-role access, then re-grant only what admins read.
revoke all on all tables in schema public from anon, authenticated;
revoke all on all sequences in schema public from anon, authenticated;
revoke all on all tables in schema private from public, anon, authenticated;

alter table public.event_settings         enable row level security;
alter table public.activities             enable row level security;
alter table public.participants           enable row level security;
alter table public.registrations          enable row level security;
alter table public.registration_activities enable row level security;
alter table public.treasure_hunt_teams    enable row level security;
alter table public.team_members           enable row level security;
alter table public.payments               enable row level security;
alter table public.payment_reservations   enable row level security;
alter table public.payment_allocations    enable row level security;
alter table public.admin_profiles         enable row level security;
alter table public.audit_log              enable row level security;
alter table public.identity_conflicts     enable row level security;
alter table public.utr_reuse_attempts     enable row level security;
alter table private.rate_limits           enable row level security;

-- An admin can see only their own admin row; this is what lets the policies
-- below ask "is the caller listed in admin_profiles?".
grant select on public.admin_profiles to authenticated;
create policy own_admin_row on public.admin_profiles
  for select to authenticated using (user_id = (select auth.uid()));

-- Admin read-only access to every other table. No INSERT/UPDATE/DELETE
-- policy exists for anyone, so browsers cannot write these tables.
do $$
declare t text;
begin
  foreach t in array array[
    'event_settings','activities','participants','registrations','registration_activities',
    'treasure_hunt_teams','team_members','payments','payment_reservations',
    'payment_allocations','audit_log','identity_conflicts','utr_reuse_attempts']
  loop
    execute format('grant select on public.%I to authenticated', t);
    execute format($f$create policy admin_read on public.%I for select to authenticated
      using (exists (select 1 from public.admin_profiles a where a.user_id = (select auth.uid())))$f$, t);
  end loop;
end $$;

-- The public site gets fee / deadline / open-or-closed from the server
-- function, not by reading event_settings directly.


-- =====================================================================
-- B6. FIRST ADMIN SETUP  (manual; NOT part of the migration above)
-- This file does not create the user and does not store a password.
--
-- Step 1 (Dashboard, by you): Authentication -> Users -> Add user, using the
--         email farismc563@gmail.com with a strong password (or send an invite),
--         and confirm the email. Then turn OFF "Allow new users to sign up"
--         so strangers cannot create accounts.
-- Step 2 (after approval): run ONLY the statement below. It matches the
--         existing, confirmed account by email and inserts nothing if the
--         account does not exist yet.
--
-- insert into public.admin_profiles (user_id, role)
-- select id, 'admin' from auth.users
-- where lower(email) = 'farismc563@gmail.com' and email_confirmed_at is not null
-- on conflict (user_id) do nothing;
--
-- Check: select count(*) from public.admin_profiles;   -- expect 1
-- Being signed in is never enough: admin power comes only from this table, and
-- no browser role can write to it.
-- =====================================================================
-- END OF FILE - NOT EXECUTED - NOT APPROVED
