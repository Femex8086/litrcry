-- DIGITAL IQ 2026 database schema v4
-- NOT EXECUTED — NOT APPROVED
--
-- Prepared for review only. Do not run this file until the schema, role setup,
-- secrets, Cloudflare binding, Auth behavior, and function contract are approved.
-- It creates no users, roles, or participant/demo records. The only seed rows
-- are the real event settings and the three real activity definitions.
--
-- Target project: computerlit / irkndpnqkextbcbgypdi / ap-northeast-2
-- All application data lives in a non-Data-API schema. Pages Functions call
-- the named RPCs over Hyperdrive using restricted Postgres login roles.
--
-- Role creation is intentionally omitted. See the architecture report for the
-- proposed app_server and app_admin role attributes and the explicit grants.

begin;

create schema if not exists private;
revoke all on schema private from public, anon, authenticated, service_role;
alter default privileges in schema private
  revoke all on tables from public, anon, authenticated, service_role;
alter default privileges in schema private
  revoke all on sequences from public, anon, authenticated, service_role;
alter default privileges in schema private
  revoke execute on functions from public, anon, authenticated, service_role;

-- No browser role, service_role, or application login receives table access.
-- RLS is still enabled on every application table as defense in depth.

create table private.event_settings (
  singleton boolean primary key default true check (singleton),
  event_name text not null default 'DIGITAL IQ 2026',
  tagline text not null default 'Learn Smart. Think Digital. Stay Ahead.',
  event_starts_at timestamptz not null default timestamptz '2026-12-02 13:30:00+05:30'
    check (event_starts_at = timestamptz '2026-12-02 13:30:00+05:30'),
  registration_enabled boolean not null default true,
  registration_opens_at timestamptz,
  registration_deadline timestamptz not null
    default timestamptz '2026-12-02 13:30:00+05:30'
    check (registration_deadline = timestamptz '2026-12-02 13:30:00+05:30'),
  constraint event_opening_before_deadline check (registration_opens_at is null or registration_opens_at < registration_deadline),
  fee_amount integer not null default 50 check (fee_amount = 50),
  venue text not null default '',
  description text not null default 'DIGITAL IQ 2026 brings computer literacy, digital awareness and technology-based challenges to students of every department.',
  contact_details text not null default '',
  upi_payee_id text,
  updated_at timestamptz not null default clock_timestamp(),
  updated_by uuid
);

insert into private.event_settings(singleton, upi_payee_id)
values (true, null);

create table private.activities (
  code text primary key check (code in ('game', 'hunt', 'react')),
  display_name text not null unique,
  is_active boolean not null default true
);

insert into private.activities(code, display_name) values
  ('game', '3D GAME CHALLENGE'),
  ('hunt', 'DIGITAL TREASURE HUNT'),
  ('react', 'REACTION MASTER');

create table private.participants (
  id uuid primary key default gen_random_uuid(),
  full_name text not null check (btrim(full_name) <> ''),
  full_name_norm text generated always as
    (lower(regexp_replace(btrim(full_name), '\s+', ' ', 'g'))) stored,
  mobile text not null check (mobile ~ '^[6-9][0-9]{9}$'),
  email text,
  department text not null default '',
  year text not null default '',
  created_at timestamptz not null default clock_timestamp(),
  updated_at timestamptz not null default clock_timestamp(),
  constraint participants_mobile_unique unique (mobile)
);

create sequence private.registration_code_seq start with 1 increment by 1;

create table private.registrations (
  id uuid primary key default gen_random_uuid(),
  registration_code text not null unique
    default ('DIQ26-' || lpad(nextval('private.registration_code_seq'::regclass)::text, 3, '0')),
  participant_id uuid not null unique references private.participants(id) on delete restrict,
  admission_number text,
  status text not null default 'registered'
    check (status in ('registered', 'cancelled')),
  created_at timestamptz not null default clock_timestamp(),
  cancelled_at timestamptz,
  cancelled_by uuid,
  constraint registration_cancel_state check (
    (status = 'registered' and cancelled_at is null) or
    (status = 'cancelled' and cancelled_at is not null)
  )
);

create index registrations_created_at_idx on private.registrations(created_at desc);
create index registrations_status_idx on private.registrations(status, created_at desc);

create table private.registration_activities (
  registration_id uuid not null references private.registrations(id) on delete restrict,
  activity_code text not null references private.activities(code) on delete restrict,
  created_at timestamptz not null default clock_timestamp(),
  primary key (registration_id, activity_code)
);

create index registration_activities_activity_idx
  on private.registration_activities(activity_code, registration_id);

create table private.treasure_hunt_teams (
  id uuid primary key default gen_random_uuid(),
  team_name text not null check (btrim(team_name) <> ''),
  leader_participant_id uuid not null references private.participants(id) on delete restrict,
  status text not null default 'active' check (status in ('active', 'dissolved')),
  created_at timestamptz not null default clock_timestamp(),
  dissolved_at timestamptz,
  dissolved_by uuid,
  constraint team_dissolved_state check (
    (status = 'active' and dissolved_at is null) or
    (status = 'dissolved' and dissolved_at is not null)
  )
);

create index teams_created_at_idx on private.treasure_hunt_teams(created_at desc);

-- Historical memberships remain attached to exactly one team. Dissolving a
-- team never deletes people or frees a participant to be silently re-matched.
create table private.team_members (
  team_id uuid not null references private.treasure_hunt_teams(id) on delete restrict,
  participant_id uuid not null unique references private.participants(id) on delete restrict,
  is_leader boolean not null default false,
  joined_at timestamptz not null default clock_timestamp(),
  primary key (team_id, participant_id)
);

create index team_members_team_idx on private.team_members(team_id);
create unique index one_team_leader_per_team on private.team_members(team_id) where is_leader;

create table private.payments (
  id uuid primary key default gen_random_uuid(),
  payer_participant_id uuid not null references private.participants(id) on delete restrict,
  team_id uuid references private.treasure_hunt_teams(id) on delete restrict,
  expected_amount integer not null check (expected_amount > 0),
  fee_snapshot integer not null check (fee_snapshot = 50),
  utr_value text not null check (length(btrim(utr_value)) between 6 and 64 and utr_value !~ '[[:space:]]'),
  utr_hmac text not null check (utr_hmac ~ '^[0-9a-f]{64}$'),
  status text not null default 'pending' check (status in ('pending', 'verified', 'rejected')),
  amount_received integer,
  reject_reason text,
  submitted_at timestamptz not null default clock_timestamp(),
  decided_at timestamptz,
  decided_by uuid,
  constraint payments_utr_hmac_unique unique (utr_hmac),
  constraint payment_decision_state check (
    (status = 'pending' and amount_received is null and decided_at is null and decided_by is null and reject_reason is null) or
    (status = 'verified' and amount_received = expected_amount and decided_at is not null and decided_by is not null and reject_reason is null) or
    (status = 'rejected' and amount_received is null and decided_at is not null and decided_by is not null and btrim(coalesce(reject_reason, '')) <> '')
  )
);

create index payments_status_submitted_idx on private.payments(status, submitted_at);
create index payments_payer_idx on private.payments(payer_participant_id, submitted_at desc);
create unique index payments_utr_value_normalized_unique on private.payments(upper(btrim(utr_value)));

create table private.payment_reservations (
  payment_id uuid not null references private.payments(id) on delete restrict,
  participant_id uuid not null references private.participants(id) on delete restrict,
  amount integer not null check (amount = 50),
  released_at timestamptz,
  primary key (payment_id, participant_id)
);

-- Pending reservations never expire. Rejection is the only operation that
-- releases a reservation. Verified reservations remain as permanent history.
create unique index one_active_reservation_per_participant
  on private.payment_reservations(participant_id) where released_at is null;
create index payment_reservations_payment_idx on private.payment_reservations(payment_id);

create table private.payment_allocations (
  id uuid primary key default gen_random_uuid(),
  payment_id uuid not null references private.payments(id) on delete restrict,
  participant_id uuid not null references private.participants(id) on delete restrict,
  amount integer not null check (amount = 50),
  created_at timestamptz not null default clock_timestamp(),
  constraint allocation_once_per_payment unique (payment_id, participant_id),
  constraint allocation_once_per_participant unique (participant_id)
);

create index payment_allocations_payment_idx on private.payment_allocations(payment_id);

create table private.admin_profiles (
  user_id uuid primary key references auth.users(id) on delete restrict,
  role text not null default 'admin' check (role = 'admin'),
  added_at timestamptz not null default clock_timestamp(),
  added_by uuid
);

-- This holds only a server-to-database signing key reference/value, never a
-- Supabase service-role key. It is inserted empty and populated only by a
-- separate owner-controlled secret provisioning step after approval.
create table private.runtime_secrets (
  key_name text primary key check (key_name in ('admin_actor_hmac')),
  secret_hex text check (secret_hex is null or secret_hex ~ '^[0-9a-f]{64}$'),
  updated_at timestamptz not null default clock_timestamp()
);
insert into private.runtime_secrets(key_name, secret_hex) values ('admin_actor_hmac', null);

-- One-use challenges prevent replay of a previously valid admin actor proof.
create table private.admin_proof_nonces (
  nonce uuid primary key,
  used_at timestamptz not null default clock_timestamp()
);
create index admin_proof_nonces_used_idx on private.admin_proof_nonces(used_at);

create table private.audit_log (
  id bigint generated always as identity primary key,
  occurred_at timestamptz not null default clock_timestamp(),
  actor uuid,
  action text not null,
  entity text not null,
  entity_id text,
  details jsonb not null default '{}'::jsonb check (jsonb_typeof(details) = 'object')
);

create index audit_log_occurred_idx on private.audit_log(occurred_at desc);
create index audit_log_entity_idx on private.audit_log(entity, entity_id, occurred_at desc);

create table private.identity_conflicts (
  id bigint generated always as identity primary key,
  occurred_at timestamptz not null default clock_timestamp(),
  kind text not null check (kind in ('name_mismatch', 'already_registered', 'already_in_team', 'identity_collision', 'other')),
  context text not null check (context in ('registration', 'team_member_add', 'status_lookup', 'admin_edit')),
  participant_id uuid references private.participants(id) on delete restrict,
  submitted_name text,
  submitted_mobile text check (submitted_mobile is null or submitted_mobile ~ '^[6-9][0-9]{9}$'),
  status text not null default 'open' check (status in ('open', 'resolved')),
  resolution text check (resolution is null or resolution in ('confirmed_distinct', 'reviewed_same_person', 'dismissed')),
  resolved_to_participant_id uuid references private.participants(id) on delete restrict,
  resolved_by uuid,
  resolved_at timestamptz,
  constraint identity_conflict_resolution_state check (
    (status = 'open' and resolution is null and resolved_by is null and resolved_at is null) or
    (status = 'resolved' and resolution is not null and resolved_by is not null and resolved_at is not null and
      ((resolution = 'reviewed_same_person' and resolved_to_participant_id is not null) or
       (resolution <> 'reviewed_same_person' and resolved_to_participant_id is null)))
  )
);

create index identity_conflicts_queue_idx on private.identity_conflicts(status, occurred_at desc);
create index identity_conflicts_resolved_pii_retention_idx
  on private.identity_conflicts(resolved_at)
  where status = 'resolved' and (submitted_name is not null or submitted_mobile is not null);

create table private.utr_reuse_attempts (
  id bigint generated always as identity primary key,
  occurred_at timestamptz not null default clock_timestamp(),
  utr_hmac text not null check (utr_hmac ~ '^[0-9a-f]{64}$'),
  existing_payment_id uuid references private.payments(id) on delete restrict,
  attempted_by_participant_id uuid references private.participants(id) on delete restrict
);

create index utr_reuse_attempts_time_idx on private.utr_reuse_attempts(occurred_at desc);

-- Application-supplied key hashes are HMAC-SHA256 values generated in a
-- server secret boundary. Raw phone numbers, IP addresses and UTRs are not
-- stored in the rate-limit or duplicate-attempt indexes.
create table private.rate_limits (
  key_hmac text not null check (key_hmac ~ '^[0-9a-f]{64}$'),
  bucket text not null,
  window_start timestamptz not null,
  hits integer not null check (hits > 0),
  primary key (key_hmac, bucket, window_start)
);

create index rate_limits_window_idx on private.rate_limits(window_start);

-- =====================================================================
-- Internal helpers and database-enforced invariants
-- =====================================================================

create function private.normalize_mobile(p_input text)
returns text
language plpgsql immutable
set search_path = ''
as $$
declare v text;
begin
  v := regexp_replace(coalesce(p_input, ''), '[^0-9]', '', 'g');
  if length(v) = 12 and left(v, 2) = '91' then v := right(v, 10); end if;
  if v ~ '^[6-9][0-9]{9}$' then return v; end if;
  return null;
end;
$$;

create function private.normalize_name(p_input text)
returns text
language sql immutable
set search_path = ''
as $$
  select lower(regexp_replace(btrim(coalesce(p_input, '')), '\s+', ' ', 'g'))
$$;

create function private.require_registration_open()
returns void
language plpgsql volatile security definer
set search_path = ''
as $$
declare s private.event_settings%rowtype;
begin
  select * into s from private.event_settings where singleton = true;
  if not found or not s.registration_enabled or
     (s.registration_opens_at is not null and clock_timestamp() < s.registration_opens_at) or
     clock_timestamp() >= s.registration_deadline then
    raise exception using errcode = 'P0001', message = 'REGISTRATION_CLOSED';
  end if;
end;
$$;

-- Rate-limit hits are ordinary transaction writes. JSON failure returns from
-- student RPCs can commit their hits; any uncaught SQL exception aborts the
-- transaction and rolls them back. Therefore this table is transactional
-- best-effort limiting, not a durable count of every rejected attempt. Use a
-- strongly consistent edge limiter as the first enforcement layer.
create function private.rate_limit_hit(p_key_hmac text, p_bucket text, p_limit integer, p_window_seconds integer)
returns boolean
language plpgsql security definer
set search_path = ''
as $$
declare v_window timestamptz; v_hits integer; v_expected_limit integer;
begin
  -- These are the only supported buckets. Exact configured limits/windows
  -- prevent callers from choosing arbitrarily large quotas or long windows.
  v_expected_limit := case p_bucket
    when 'register_ip' then 40 when 'register_mobile' then 5
    when 'team_ip' then 40 when 'team_mobile' then 5
    when 'identify_ip' then 200 when 'identify_mobile' then 5
    when 'quote_ip' then 200 when 'quote_mobile' then 5
    when 'payment_ip' then 50 when 'payment_mobile' then 5
    else null end;
  if p_key_hmac is null or p_key_hmac !~ '^[0-9a-f]{64}$' or
     v_expected_limit is null or p_limit is null or p_window_seconds is null or
     p_limit <> v_expected_limit or p_window_seconds <> 900 or
     p_limit < 1 or p_limit > 200 or p_window_seconds < 60 or p_window_seconds > 3600 then
    return false;
  end if;
  v_window := to_timestamp(floor(extract(epoch from clock_timestamp()) / p_window_seconds) * p_window_seconds);
  insert into private.rate_limits(key_hmac, bucket, window_start, hits)
  values (p_key_hmac, p_bucket, v_window, 1)
  on conflict (key_hmac, bucket, window_start)
  do update set hits = private.rate_limits.hits + 1
  returning hits into v_hits;
  return v_hits <= p_limit;
end;
$$;

create function private.write_audit(p_actor uuid, p_action text, p_entity text, p_entity_id text, p_details jsonb default '{}'::jsonb)
returns void
language plpgsql security definer
set search_path = ''
as $$
begin
  insert into private.audit_log(actor, action, entity, entity_id, details)
  values (p_actor, p_action, p_entity, p_entity_id, coalesce(p_details, '{}'::jsonb));
end;
$$;

create function private.admin_proof_message(
  p_actor uuid, p_issued_at_epoch bigint, p_nonce uuid,
  p_operation text, p_args jsonb
)
returns text
language plpgsql immutable security definer
set search_path = ''
set timezone = 'UTC'
as $$
begin
  if p_actor is null or p_issued_at_epoch is null or p_nonce is null or
     p_operation is null or p_args is null or jsonb_typeof(p_args) <> 'object' or
     p_operation not in (
       'admin_verify_payment', 'admin_reject_payment', 'admin_update_settings',
       'admin_update_upi_payee', 'admin_get_overview', 'admin_list_registrations',
       'admin_get_registration', 'admin_update_registration', 'admin_cancel_registration',
       'admin_list_payments', 'admin_list_identity_conflicts',
       'admin_resolve_identity_conflict', 'admin_purge_identity_conflict_pii'
     ) then
    raise exception using errcode = '22023', message = 'INVALID_ADMIN_PROOF_CONTEXT';
  end if;
  return 'DIGITALIQ-ADMIN-V2|' || lower(p_actor::text) || '|' ||
    p_issued_at_epoch::text || '|' || lower(p_nonce::text) || '|' ||
    p_operation || '|' || encode(extensions.digest(convert_to(p_args::text, 'UTF8'), 'sha256'), 'hex')
  ;
end;
$$;

create function private.assert_admin(
  p_actor uuid,
  p_issued_at_epoch bigint,
  p_nonce uuid,
  p_signature text,
  p_operation text,
  p_args jsonb
)
returns void
language plpgsql volatile security definer
set search_path = ''
as $$
declare v_secret text; v_expected text; v_rows integer;
begin
  -- The signature binds actor, timestamp, nonce, operation, and SHA-256 of
  -- PostgreSQL's canonical jsonb text for the arguments. Cloudflare obtains
  -- this non-secret message from admin_proof_message, then signs it with the
  -- separate HMAC key only after validating the Supabase Auth JWT.
  -- Nonce insertion is transaction-scoped: a later SQL exception rolls it
  -- back. The Cloudflare handler must claim each nonce in a strongly consistent
  -- Durable Object before the admin RPC and never retry with the same proof.
  if session_user <> 'app_admin' or p_actor is null or not exists (
    select 1 from private.admin_profiles a where a.user_id = p_actor and a.role = 'admin'
  ) then
    raise exception using errcode = '42501', message = 'NOT_AUTHORIZED';
  end if;
  if p_nonce is null or p_issued_at_epoch is null or p_operation is null or p_args is null or
     abs(extract(epoch from clock_timestamp())::bigint - p_issued_at_epoch) > 120 then
    raise exception using errcode = '42501', message = 'NOT_AUTHORIZED';
  end if;
  select s.secret_hex into v_secret from private.runtime_secrets s where s.key_name = 'admin_actor_hmac';
  if v_secret is null then raise exception using errcode = '55000', message = 'ADMIN_PROOF_NOT_CONFIGURED'; end if;
  v_expected := encode(extensions.hmac(
    convert_to(private.admin_proof_message(p_actor, p_issued_at_epoch, p_nonce, p_operation, p_args), 'UTF8'),
    decode(v_secret, 'hex'), 'sha256'), 'hex');
  if p_signature is null or lower(p_signature) <> v_expected then
    raise exception using errcode = '42501', message = 'NOT_AUTHORIZED';
  end if;
  insert into private.admin_proof_nonces(nonce) values (p_nonce) on conflict do nothing;
  get diagnostics v_rows = row_count;
  if v_rows <> 1 then raise exception using errcode = '42501', message = 'NOT_AUTHORIZED'; end if;
end;
$$;

create function private.assert_team_shape(p_team_id uuid)
returns void
language plpgsql security definer
set search_path = ''
as $$
declare n integer; v_leader uuid; v_leader_is_member boolean; v_status text;
begin
  select t.leader_participant_id, t.status into v_leader, v_status
    from private.treasure_hunt_teams t where t.id = p_team_id;
  if not found then return; end if;
  select count(*), bool_or(m.participant_id = v_leader and m.is_leader)
    into n, v_leader_is_member
    from private.team_members m where m.team_id = p_team_id;
  if n <> 2 or not coalesce(v_leader_is_member, false) then
    raise exception using errcode = '23514', message = 'TEAM_REQUIRES_TWO_DISTINCT_MEMBERS';
  end if;
  if v_status = 'active' and exists (
    select 1 from private.team_members m where m.team_id = p_team_id and not exists (
      select 1 from private.registrations r join private.registration_activities ra
        on ra.registration_id = r.id and ra.activity_code = 'hunt'
      where r.participant_id = m.participant_id and r.status = 'registered'
    )
  ) then
    raise exception using errcode = '23514', message = 'TEAM_MEMBERS_REQUIRE_HUNT_SELECTION';
  end if;
end;
$$;

create function private.check_team_invariant_trigger()
returns trigger
language plpgsql security definer
set search_path = ''
as $$
declare v_team uuid; v_registration uuid; v_participant uuid;
begin
  if tg_table_name = 'treasure_hunt_teams' then
    if tg_op <> 'INSERT' then perform private.assert_team_shape(old.id); end if;
    if tg_op <> 'DELETE' and (tg_op = 'INSERT' or new.id is distinct from old.id) then
      perform private.assert_team_shape(new.id);
    end if;
  elsif tg_table_name = 'team_members' then
    if tg_op <> 'INSERT' then perform private.assert_team_shape(old.team_id); end if;
    if tg_op <> 'DELETE' and (tg_op = 'INSERT' or new.team_id is distinct from old.team_id) then
      perform private.assert_team_shape(new.team_id);
    end if;
  else
    for v_registration in
      select distinct x.registration_id
      from (values
        (case when tg_op <> 'INSERT' then old.registration_id end),
        (case when tg_op <> 'DELETE' then new.registration_id end)
      ) as x(registration_id)
      where x.registration_id is not null
    loop
      select r.participant_id into v_participant from private.registrations r where r.id = v_registration;
      if exists (select 1 from private.registration_activities ra where ra.registration_id = v_registration and ra.activity_code = 'hunt') and
         not exists (select 1 from private.team_members m join private.treasure_hunt_teams t on t.id = m.team_id and t.status = 'active' where m.participant_id = v_participant) then
        raise exception using errcode = '23514', message = 'TREASURE_HUNT_REQUIRES_ACTIVE_TEAM';
      end if;
      if exists (select 1 from private.team_members m join private.treasure_hunt_teams t on t.id = m.team_id and t.status = 'active' where m.participant_id = v_participant) and
         not exists (select 1 from private.registration_activities ra where ra.registration_id = v_registration and ra.activity_code = 'hunt') then
        raise exception using errcode = '23514', message = 'TEAM_MEMBER_REQUIRES_HUNT_SELECTION';
      end if;
    end loop;
  end if;
  return null;
end;
$$;

create constraint trigger team_shape_from_team
  after insert or update on private.treasure_hunt_teams
  deferrable initially deferred for each row execute function private.check_team_invariant_trigger();
create constraint trigger team_shape_from_members
  after insert or update or delete on private.team_members
  deferrable initially deferred for each row execute function private.check_team_invariant_trigger();
create constraint trigger team_shape_from_activities
  after insert or update or delete on private.registration_activities
  deferrable initially deferred for each row execute function private.check_team_invariant_trigger();

create function private.guard_payment_update()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if new.id <> old.id or new.payer_participant_id <> old.payer_participant_id or
     new.team_id is distinct from old.team_id or new.expected_amount <> old.expected_amount or
     new.fee_snapshot <> old.fee_snapshot or new.utr_value <> old.utr_value or new.utr_hmac <> old.utr_hmac or
     new.submitted_at <> old.submitted_at then
    raise exception using errcode = '23514', message = 'PAYMENT_SUBMISSION_IS_IMMUTABLE';
  end if;
  if new.status is distinct from old.status then
    if session_user <> 'app_admin' or old.status <> 'pending' or
       (new.status = 'verified' and current_setting('app.diq_payment_transition', true) is distinct from 'verify:' || old.id::text) or
       (new.status = 'rejected' and current_setting('app.diq_payment_transition', true) is distinct from 'reject:' || old.id::text) or
       new.status not in ('verified', 'rejected') then
      raise exception using errcode = '42501', message = 'PAYMENT_STATUS_TRANSITION_NOT_AUTHORIZED';
    end if;
  elsif new.amount_received is distinct from old.amount_received or
        new.reject_reason is distinct from old.reject_reason or
        new.decided_at is distinct from old.decided_at or new.decided_by is distinct from old.decided_by then
    raise exception using errcode = '42501', message = 'PAYMENT_DECISION_FIELDS_ARE_IMMUTABLE';
  end if;
  return new;
end;
$$;

create trigger payments_update_guard
  before update on private.payments
  for each row execute function private.guard_payment_update();

create function private.guard_allocation_insert()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if session_user <> 'app_admin' or
     current_setting('app.diq_verified_payment', true) is distinct from new.payment_id::text then
    raise exception using errcode = '42501', message = 'ALLOCATION_REQUIRES_ADMIN_VERIFICATION';
  end if;
  return new;
end;
$$;

create trigger allocation_insert_guard
  before insert on private.payment_allocations
  for each row execute function private.guard_allocation_insert();

create function private.validate_payment_reservation_total(p_payment_id uuid)
returns void
language plpgsql security definer
set search_path = ''
as $$
declare v_expected integer; v_total integer;
begin
  select p.expected_amount into v_expected from private.payments p where p.id = p_payment_id;
  if not found then return; end if;
  select coalesce(sum(r.amount), 0) into v_total
    from private.payment_reservations r where r.payment_id = p_payment_id;
  if v_total <> v_expected then
    raise exception using errcode = '23514', message = 'RESERVATIONS_MUST_EQUAL_EXPECTED_AMOUNT';
  end if;
end;
$$;

create function private.assert_payment_reservation_total()
returns trigger
language plpgsql security definer
set search_path = ''
as $$
begin
  if tg_table_name = 'payments' then
    if tg_op <> 'INSERT' then perform private.validate_payment_reservation_total(old.id); end if;
    if tg_op <> 'DELETE' then perform private.validate_payment_reservation_total(new.id); end if;
  else
    if tg_op <> 'INSERT' then perform private.validate_payment_reservation_total(old.payment_id); end if;
    if tg_op <> 'DELETE' and (tg_op = 'INSERT' or new.payment_id is distinct from old.payment_id) then
      perform private.validate_payment_reservation_total(new.payment_id);
    end if;
  end if;
  return null;
end;
$$;

create constraint trigger reservation_total_from_payment
  after insert on private.payments deferrable initially deferred
  for each row execute function private.assert_payment_reservation_total();
create constraint trigger reservation_total_from_reservation
  after insert or update or delete on private.payment_reservations deferrable initially deferred
  for each row execute function private.assert_payment_reservation_total();

create function private.validate_payment_allocation_total(p_payment_id uuid)
returns void
language plpgsql security definer
set search_path = ''
as $$
declare v_expected integer; v_status text; v_allocated integer;
begin
  select p.expected_amount, p.status into v_expected, v_status
    from private.payments p where p.id = p_payment_id;
  if not found then return; end if;
  select coalesce(sum(a.amount), 0) into v_allocated
    from private.payment_allocations a where a.payment_id = p_payment_id;
  if v_status = 'verified' and v_allocated <> v_expected then
    raise exception using errcode = '23514', message = 'VERIFIED_PAYMENT_REQUIRES_FULL_ALLOCATION';
  end if;
  if v_status <> 'verified' and v_allocated <> 0 then
    raise exception using errcode = '23514', message = 'ALLOCATIONS_REQUIRE_VERIFIED_PAYMENT';
  end if;
end;
$$;

create function private.assert_payment_allocation_total()
returns trigger
language plpgsql security definer
set search_path = ''
as $$
begin
  if tg_table_name = 'payments' then
    if tg_op <> 'INSERT' then perform private.validate_payment_allocation_total(old.id); end if;
    if tg_op <> 'DELETE' then perform private.validate_payment_allocation_total(new.id); end if;
  else
    if tg_op <> 'INSERT' then perform private.validate_payment_allocation_total(old.payment_id); end if;
    if tg_op <> 'DELETE' and (tg_op = 'INSERT' or new.payment_id is distinct from old.payment_id) then
      perform private.validate_payment_allocation_total(new.payment_id);
    end if;
  end if;
  return null;
end;
$$;

create constraint trigger allocation_total_from_payment
  after insert or update on private.payments deferrable initially deferred
  for each row execute function private.assert_payment_allocation_total();
create constraint trigger allocation_total_from_allocation
  after insert or update or delete on private.payment_allocations deferrable initially deferred
  for each row execute function private.assert_payment_allocation_total();

create function private.enforce_deadline_on_insert()
returns trigger
language plpgsql security definer
set search_path = ''
as $$
begin
  perform private.require_registration_open();
  return new;
end;
$$;

create trigger participant_deadline_guard before insert on private.participants
  for each row execute function private.enforce_deadline_on_insert();
create trigger registration_deadline_guard before insert on private.registrations
  for each row execute function private.enforce_deadline_on_insert();
create trigger activity_deadline_guard before insert on private.registration_activities
  for each row execute function private.enforce_deadline_on_insert();
create trigger team_deadline_guard before insert on private.treasure_hunt_teams
  for each row execute function private.enforce_deadline_on_insert();
create trigger payment_deadline_guard before insert on private.payments
  for each row execute function private.enforce_deadline_on_insert();

create function private.audit_settings_update()
returns trigger
language plpgsql security definer
set search_path = ''
as $$
begin
  new.updated_at := clock_timestamp();
  insert into private.audit_log(actor, action, entity, entity_id, details)
  values (new.updated_by, 'settings_updated', 'event_settings', 'main',
    jsonb_build_object(
      'registration_enabled_changed', old.registration_enabled is distinct from new.registration_enabled,
      'registration_opens_at_changed', old.registration_opens_at is distinct from new.registration_opens_at,
      'event_name_changed', old.event_name is distinct from new.event_name,
      'tagline_changed', old.tagline is distinct from new.tagline,
      'venue_changed', old.venue is distinct from new.venue,
      'description_changed', old.description is distinct from new.description,
      'contact_details_changed', old.contact_details is distinct from new.contact_details,
      'upi_payee_id_changed', old.upi_payee_id is distinct from new.upi_payee_id));
  return new;
end;
$$;

create trigger event_settings_audit
  before update on private.event_settings
  for each row execute function private.audit_settings_update();

-- =====================================================================
-- Application entry points. Every SECURITY DEFINER routine uses a fixed empty
-- search_path and fully qualified object names. No dynamic SQL is used.
-- =====================================================================

create function private.get_event_snapshot()
returns jsonb
language sql volatile security definer
set search_path = ''
as $$
  select jsonb_build_object(
    'event_name', s.event_name,
    'tagline', s.tagline,
    'event_starts_at', s.event_starts_at,
    'registration_enabled', s.registration_enabled,
    'registration_opens_at', s.registration_opens_at,
    'registration_deadline', s.registration_deadline,
    'fee_amount', s.fee_amount,
    'venue', s.venue,
    'description', s.description,
    'contact_details', s.contact_details,
    'upi_payee_id', s.upi_payee_id,
    'registration_open_now', (s.registration_enabled and (s.registration_opens_at is null or clock_timestamp() >= s.registration_opens_at) and clock_timestamp() < s.registration_deadline),
    'activities', (select jsonb_agg(jsonb_build_object('code', a.code, 'name', a.display_name) order by a.code) from private.activities a where a.is_active)
  ) from private.event_settings s where s.singleton = true
$$;

create function private.register_participant(
  p_full_name text,
  p_mobile text,
  p_email text,
  p_department text,
  p_year text,
  p_admission_number text,
  p_activity_codes text[],
  p_ip_key_hmac text,
  p_mobile_key_hmac text,
  p_team_name text,
  p_second_member jsonb
)
returns jsonb
language plpgsql security definer
set search_path = ''
as $$
declare v_mobile text; v_name text; v_id uuid; v_registration uuid; v_activity text; v_team_result jsonb;
begin
  if not private.rate_limit_hit(p_ip_key_hmac, 'register_ip', 40, 900) or
     not private.rate_limit_hit(p_mobile_key_hmac, 'register_mobile', 5, 900) then
    return jsonb_build_object('ok', false, 'code', 'REQUEST_UNAVAILABLE');
  end if;
  v_mobile := private.normalize_mobile(p_mobile);
  v_name := private.normalize_name(p_full_name);
  if v_mobile is null or v_name = '' or coalesce(array_length(p_activity_codes, 1), 0) < 1 or
     exists (select 1 from unnest(p_activity_codes) as u(code) where u.code is null or u.code not in ('game', 'hunt', 'react')) or
     (('hunt' = any(p_activity_codes)) and (btrim(coalesce(p_team_name, '')) = '' or p_second_member is null)) or
     (not ('hunt' = any(p_activity_codes)) and (p_team_name is not null or p_second_member is not null)) then
    return jsonb_build_object('ok', false, 'code', 'CHECK_DETAILS_OR_TEAM');
  end if;
  perform private.require_registration_open();
  if exists (select 1 from private.participants p where p.mobile = v_mobile) then
    select p.id into v_id from private.participants p where p.mobile = v_mobile;
    insert into private.identity_conflicts(kind, context, participant_id, submitted_name, submitted_mobile)
    values (case when exists(select 1 from private.participants p where p.id = v_id and p.full_name_norm <> v_name) then 'name_mismatch' else 'already_registered' end,
      'registration', v_id, btrim(p_full_name), v_mobile);
    return jsonb_build_object('ok', false, 'code', 'REQUEST_UNAVAILABLE');
  end if;
  begin
    insert into private.participants(full_name, mobile, email, department, year)
    values (btrim(p_full_name), v_mobile, nullif(btrim(p_email), ''), coalesce(btrim(p_department), ''), coalesce(btrim(p_year), ''))
    returning id into v_id;
    insert into private.registrations(participant_id, admission_number)
    values (v_id, nullif(btrim(p_admission_number), '')) returning id into v_registration;
    foreach v_activity in array array_remove(p_activity_codes, 'hunt') loop
      insert into private.registration_activities(registration_id, activity_code)
      values (v_registration, v_activity) on conflict do nothing;
    end loop;
    if 'hunt' = any(p_activity_codes) then
      v_team_result := private.create_treasure_hunt_team(p_full_name, v_mobile, p_team_name,
        p_second_member, p_ip_key_hmac, p_mobile_key_hmac);
      if coalesce((v_team_result->>'ok')::boolean, false) is not true then
        raise exception using errcode = 'PZ001', message = 'TEAM_CREATION_FAILED';
      end if;
      return jsonb_build_object('ok', true, 'registration_id', v_registration,
        'registration_code', (select r.registration_code from private.registrations r where r.id = v_registration),
        'team_id', v_team_result->'team_id', 'second_registration_code', v_team_result->'second_registration_code');
    end if;
    return jsonb_build_object('ok', true, 'registration_id', v_registration,
      'registration_code', (select r.registration_code from private.registrations r where r.id = v_registration));
  exception when sqlstate 'PZ001' then
    insert into private.identity_conflicts(kind, context, submitted_name, submitted_mobile)
    values ('other', 'team_member_add', btrim(p_second_member->>'full_name'), private.normalize_mobile(p_second_member->>'mobile'));
    return jsonb_build_object('ok', false, 'code', 'REQUEST_UNAVAILABLE');
  when unique_violation then
    insert into private.identity_conflicts(kind, context, submitted_name, submitted_mobile)
    values ('identity_collision', 'registration', btrim(p_full_name), v_mobile);
    return jsonb_build_object('ok', false, 'code', 'REQUEST_UNAVAILABLE');
  end;
end;
$$;

create function private.create_treasure_hunt_team(
  p_leader_full_name text,
  p_leader_mobile text,
  p_team_name text,
  p_second_member jsonb,
  p_ip_key_hmac text,
  p_leader_mobile_key_hmac text
)
returns jsonb
language plpgsql security definer
set search_path = ''
as $$
declare
  v_leader_mobile text; v_second_mobile text; v_leader_id uuid; v_second_id uuid;
  v_leader_reg uuid; v_second_reg uuid; v_team uuid; v_name text; v_second_name text;
  v_second_email text; v_second_department text; v_second_year text; v_second_admission text;
  v_code text;
begin
  if not private.rate_limit_hit(p_ip_key_hmac, 'team_ip', 40, 900) or
     not private.rate_limit_hit(p_leader_mobile_key_hmac, 'team_mobile', 5, 900) then
    return jsonb_build_object('ok', false, 'code', 'REQUEST_UNAVAILABLE');
  end if;
  v_leader_mobile := private.normalize_mobile(p_leader_mobile);
  v_second_mobile := private.normalize_mobile(p_second_member->>'mobile');
  v_name := private.normalize_name(p_leader_full_name);
  v_second_name := private.normalize_name(p_second_member->>'full_name');
  if p_second_member is null or jsonb_typeof(p_second_member) <> 'object' or
     (p_second_member ? 'activities' and jsonb_typeof(p_second_member->'activities') <> 'array') or
     v_leader_mobile is null or v_second_mobile is null or v_leader_mobile = v_second_mobile or
     v_name = '' or v_second_name = '' or btrim(coalesce(p_team_name, '')) = '' or
     coalesce(jsonb_array_length(coalesce(p_second_member->'activities', '[]'::jsonb)), 0) > 2 then
    return jsonb_build_object('ok', false, 'code', 'REQUEST_UNAVAILABLE');
  end if;
  if exists (select 1 from jsonb_array_elements_text(coalesce(p_second_member->'activities', '[]'::jsonb)) as a(code) where a.code is null or a.code not in ('game', 'react')) then
    return jsonb_build_object('ok', false, 'code', 'REQUEST_UNAVAILABLE');
  end if;
  perform private.require_registration_open();
  select p.id into v_leader_id from private.participants p where p.mobile = v_leader_mobile and p.full_name_norm = v_name for update;
  if v_leader_id is null then
    insert into private.identity_conflicts(kind, context, submitted_name, submitted_mobile)
    values ('name_mismatch', 'team_member_add', btrim(p_leader_full_name), v_leader_mobile);
    return jsonb_build_object('ok', false, 'code', 'REQUEST_UNAVAILABLE');
  end if;
  if exists (select 1 from private.team_members m join private.treasure_hunt_teams t on t.id = m.team_id where m.participant_id = v_leader_id and t.status = 'active') then
    insert into private.identity_conflicts(kind, context, participant_id, submitted_name, submitted_mobile)
    values ('already_in_team', 'team_member_add', v_leader_id, btrim(p_leader_full_name), v_leader_mobile);
    return jsonb_build_object('ok', false, 'code', 'REQUEST_UNAVAILABLE');
  end if;
  select r.id into v_leader_reg from private.registrations r where r.participant_id = v_leader_id and r.status = 'registered' for update;
  if v_leader_reg is null then return jsonb_build_object('ok', false, 'code', 'REQUEST_UNAVAILABLE'); end if;

  select p.id into v_second_id from private.participants p where p.mobile = v_second_mobile for update;
  if v_second_id is not null and not exists (
    select 1 from private.participants p where p.id = v_second_id and p.full_name_norm = v_second_name
  ) then
    insert into private.identity_conflicts(kind, context, participant_id, submitted_name, submitted_mobile)
    values ('name_mismatch', 'team_member_add', v_second_id, btrim(p_second_member->>'full_name'), v_second_mobile);
    return jsonb_build_object('ok', false, 'code', 'REQUEST_UNAVAILABLE');
  end if;
  if v_second_id is not null and exists (select 1 from private.team_members m where m.participant_id = v_second_id) then
    insert into private.identity_conflicts(kind, context, participant_id, submitted_name, submitted_mobile)
    values ('already_in_team', 'team_member_add', v_second_id, btrim(p_second_member->>'full_name'), v_second_mobile);
    return jsonb_build_object('ok', false, 'code', 'REQUEST_UNAVAILABLE');
  end if;

  v_second_email := nullif(btrim(p_second_member->>'email'), '');
  v_second_department := coalesce(btrim(p_second_member->>'department'), '');
  v_second_year := coalesce(btrim(p_second_member->>'year'), '');
  v_second_admission := nullif(btrim(p_second_member->>'admission_number'), '');
  begin
    if v_second_id is null then
      insert into private.participants(full_name, mobile, email, department, year)
      values (btrim(p_second_member->>'full_name'), v_second_mobile, v_second_email, v_second_department, v_second_year)
      returning id into v_second_id;
    end if;
    insert into private.registrations(participant_id, admission_number)
      values (v_second_id, v_second_admission) on conflict (participant_id) do nothing;
    select r.id into v_second_reg from private.registrations r where r.participant_id = v_second_id and r.status = 'registered' for update;
    if v_second_reg is null then return jsonb_build_object('ok', false, 'code', 'REQUEST_UNAVAILABLE'); end if;
    insert into private.treasure_hunt_teams(team_name, leader_participant_id)
      values (btrim(p_team_name), v_leader_id) returning id into v_team;
    insert into private.team_members(team_id, participant_id, is_leader)
      values (v_team, v_leader_id, true), (v_team, v_second_id, false);
    insert into private.registration_activities(registration_id, activity_code)
      values (v_leader_reg, 'hunt'), (v_second_reg, 'hunt') on conflict do nothing;
    if p_second_member ? 'activities' then
      insert into private.registration_activities(registration_id, activity_code)
      select v_second_reg, x from jsonb_array_elements_text(p_second_member->'activities') a(x)
      on conflict do nothing;
    end if;
    return jsonb_build_object('ok', true, 'team_id', v_team,
      'leader_registration_code', (select r.registration_code from private.registrations r where r.id = v_leader_reg),
      'second_registration_code', (select r.registration_code from private.registrations r where r.id = v_second_reg));
  exception when unique_violation then
    insert into private.identity_conflicts(kind, context, participant_id, submitted_name, submitted_mobile)
    values ('identity_collision', 'team_member_add', v_second_id, btrim(p_second_member->>'full_name'), v_second_mobile);
    return jsonb_build_object('ok', false, 'code', 'REQUEST_UNAVAILABLE');
  end;
end;
$$;

create function private.identify_second_team_member(
  p_full_name text,
  p_mobile text,
  p_ip_key_hmac text,
  p_mobile_key_hmac text
)
returns jsonb
language plpgsql security definer
set search_path = ''
as $$
declare v_mobile text; v_name text; v_participant uuid; v_registration uuid;
begin
  if not private.rate_limit_hit(p_ip_key_hmac, 'identify_ip', 200, 900) or
     not private.rate_limit_hit(p_mobile_key_hmac, 'identify_mobile', 5, 900) then
    return jsonb_build_object('ok', false, 'code', 'REQUEST_UNAVAILABLE');
  end if;
  v_mobile := private.normalize_mobile(p_mobile);
  v_name := private.normalize_name(p_full_name);
  if v_mobile is null or v_name = '' then return jsonb_build_object('ok', false, 'code', 'REQUEST_UNAVAILABLE'); end if;
  select p.id into v_participant from private.participants p where p.mobile = v_mobile and p.full_name_norm = v_name;
  if v_participant is null then
    if exists (select 1 from private.participants p where p.mobile = v_mobile) then
      insert into private.identity_conflicts(kind, context, participant_id, submitted_name, submitted_mobile)
      select 'name_mismatch', 'status_lookup', p.id, btrim(p_full_name), v_mobile from private.participants p where p.mobile = v_mobile;
    end if;
    return jsonb_build_object('ok', false, 'code', 'REQUEST_UNAVAILABLE');
  end if;
  select r.id into v_registration from private.registrations r where r.participant_id = v_participant and r.status = 'registered';
  return jsonb_build_object(
    'ok', true,
    'registration_code', (select r.registration_code from private.registrations r where r.id = v_registration),
    'registration_status', case when v_registration is null then 'not_registered' else 'registered' end,
    'activities', coalesce((select jsonb_agg(ra.activity_code order by ra.activity_code) from private.registration_activities ra where ra.registration_id = v_registration), '[]'::jsonb),
    'team_name', (select t.team_name from private.team_members m join private.treasure_hunt_teams t on t.id = m.team_id where m.participant_id = v_participant and t.status = 'active'),
    'payment_status', case
      when exists(select 1 from private.payment_allocations a where a.participant_id = v_participant) then 'covered'
      when exists(select 1 from private.payment_reservations r join private.payments p on p.id = r.payment_id where r.participant_id = v_participant and r.released_at is null and p.status = 'pending') then 'pending'
      when exists(select 1 from private.payments p join private.payment_reservations r on r.payment_id = p.id where r.participant_id = v_participant and p.status = 'rejected') then 'rejected'
      else 'unpaid' end
  );
end;
$$;

create function private.lookup_participant_status(
  p_full_name text,
  p_mobile text,
  p_ip_key_hmac text,
  p_mobile_key_hmac text
)
returns jsonb
language plpgsql security definer
set search_path = ''
as $$
begin
  return private.identify_second_team_member(p_full_name, p_mobile, p_ip_key_hmac, p_mobile_key_hmac);
end;
$$;

create function private.quote_fee(
  p_full_name text,
  p_mobile text,
  p_ip_key_hmac text,
  p_mobile_key_hmac text
)
returns jsonb
language plpgsql security definer
set search_path = ''
as $$
declare v_mobile text; v_name text; v_participant uuid; v_pending boolean; v_count integer; v_fee integer;
begin
  if not private.rate_limit_hit(p_ip_key_hmac, 'quote_ip', 200, 900) or
     not private.rate_limit_hit(p_mobile_key_hmac, 'quote_mobile', 5, 900) then
    return jsonb_build_object('ok', false, 'code', 'REQUEST_UNAVAILABLE');
  end if;
  v_mobile := private.normalize_mobile(p_mobile); v_name := private.normalize_name(p_full_name);
  select p.id into v_participant from private.participants p where p.mobile = v_mobile and p.full_name_norm = v_name;
  if v_participant is null then return jsonb_build_object('ok', false, 'code', 'REQUEST_UNAVAILABLE'); end if;
  select exists (
    select 1 from private.team_members m join private.treasure_hunt_teams t on t.id = m.team_id and t.status = 'active'
    join private.payment_reservations pr on pr.participant_id = m.participant_id and pr.released_at is null
    join private.payments p on p.id = pr.payment_id and p.status = 'pending'
    where m.team_id = (select m2.team_id from private.team_members m2 where m2.participant_id = v_participant)
  ) or exists (
    select 1 from private.payment_reservations pr join private.payments p on p.id = pr.payment_id and p.status = 'pending'
    where pr.participant_id = v_participant and pr.released_at is null
  ) into v_pending;
  if v_pending then return jsonb_build_object('ok', true, 'payment_status', 'pending', 'participant_count', 0, 'amount_rupees', 0); end if;
  select count(*) into v_count
  from (select v_participant as id union
        select m.participant_id from private.team_members m
        join private.treasure_hunt_teams t on t.id = m.team_id and t.status = 'active'
        where m.team_id = (select m2.team_id from private.team_members m2 where m2.participant_id = v_participant)) g
  where not exists (select 1 from private.payment_allocations a where a.participant_id = g.id);
  select s.fee_amount into v_fee from private.event_settings s where s.singleton = true;
  return jsonb_build_object('ok', true, 'payment_status', case when v_count = 0 then 'covered' else 'unpaid' end,
    'participant_count', v_count, 'fee_per_participant', v_fee, 'amount_rupees', v_count * v_fee);
end;
$$;

create function private.submit_payment(
  p_full_name text,
  p_mobile text,
  p_utr_value text,
  p_utr_hmac text,
  p_ip_key_hmac text,
  p_mobile_key_hmac text
)
returns jsonb
language plpgsql security definer
set search_path = ''
as $$
declare
  v_mobile text; v_name text; v_payer uuid; v_team uuid; v_expected integer; v_fee integer;
  v_payment uuid; v_existing uuid; v_participant uuid; v_pending boolean;
begin
  if not private.rate_limit_hit(p_ip_key_hmac, 'payment_ip', 50, 900) or
     not private.rate_limit_hit(p_mobile_key_hmac, 'payment_mobile', 5, 900) then
    return jsonb_build_object('ok', false, 'code', 'REQUEST_UNAVAILABLE');
  end if;
  v_mobile := private.normalize_mobile(p_mobile); v_name := private.normalize_name(p_full_name);
  if v_mobile is null or v_name = '' or p_utr_value is null or length(btrim(p_utr_value)) not between 6 and 64 or
     p_utr_value ~ '[[:space:]]' or p_utr_hmac is null or p_utr_hmac !~ '^[0-9a-f]{64}$' then
    return jsonb_build_object('ok', false, 'code', 'REQUEST_UNAVAILABLE');
  end if;
  perform private.require_registration_open();
  select p.id into v_payer from private.participants p where p.mobile = v_mobile and p.full_name_norm = v_name;
  if v_payer is null or not exists(select 1 from private.registrations r where r.participant_id = v_payer and r.status = 'registered') then
    return jsonb_build_object('ok', false, 'code', 'REQUEST_UNAVAILABLE');
  end if;
  select m.team_id into v_team from private.team_members m join private.treasure_hunt_teams t on t.id = m.team_id and t.status = 'active' where m.participant_id = v_payer;
  perform 1 from private.participants p where p.id in (
    select v_payer union select m.participant_id from private.team_members m where m.team_id = v_team
  ) order by p.id for update;
  if not exists(select 1 from private.registrations r where r.participant_id = v_payer and r.status = 'registered') then
    return jsonb_build_object('ok', false, 'code', 'REQUEST_UNAVAILABLE');
  end if;
  if exists (
    select 1 from private.payment_reservations pr join private.payments p on p.id = pr.payment_id and p.status = 'pending'
    where pr.participant_id in (select v_payer union select m.participant_id from private.team_members m where m.team_id = v_team)
      and pr.released_at is null
  ) then return jsonb_build_object('ok', false, 'code', 'REQUEST_UNAVAILABLE'); end if;
  select count(*) * s.fee_amount into v_expected
  from (select v_payer as id union select m.participant_id from private.team_members m where m.team_id = v_team) g
  cross join private.event_settings s
  where s.singleton = true and not exists (select 1 from private.payment_allocations a where a.participant_id = g.id)
  group by s.fee_amount;
  if coalesce(v_expected, 0) = 0 then return jsonb_build_object('ok', false, 'code', 'REQUEST_UNAVAILABLE'); end if;
  select p.id into v_existing from private.payments p
    where p.utr_hmac = p_utr_hmac or upper(btrim(p.utr_value)) = upper(btrim(p_utr_value));
  if v_existing is not null then
    insert into private.utr_reuse_attempts(utr_hmac, existing_payment_id, attempted_by_participant_id)
    values (p_utr_hmac, v_existing, v_payer);
    return jsonb_build_object('ok', false, 'code', 'REQUEST_UNAVAILABLE');
  end if;
  select s.fee_amount into v_fee from private.event_settings s where s.singleton = true;
  begin
    insert into private.payments(payer_participant_id, team_id, expected_amount, fee_snapshot, utr_value, utr_hmac)
      values (v_payer, v_team, v_expected, v_fee, btrim(p_utr_value), p_utr_hmac) returning id into v_payment;
    insert into private.payment_reservations(payment_id, participant_id, amount)
    select v_payment, g.id, v_fee
    from (select v_payer as id union select m.participant_id from private.team_members m where m.team_id = v_team) g
    where not exists (select 1 from private.payment_allocations a where a.participant_id = g.id);
    return jsonb_build_object('ok', true, 'payment_id', v_payment, 'expected_amount', v_expected, 'currency', 'INR', 'status', 'pending');
  exception when unique_violation then
    select p.id into v_existing from private.payments p
      where p.utr_hmac = p_utr_hmac or upper(btrim(p.utr_value)) = upper(btrim(p_utr_value));
    insert into private.utr_reuse_attempts(utr_hmac, existing_payment_id, attempted_by_participant_id)
      values (p_utr_hmac, v_existing, v_payer);
    return jsonb_build_object('ok', false, 'code', 'REQUEST_UNAVAILABLE');
  end;
end;
$$;

create function private.admin_verify_payment(
  p_admin uuid,
  p_issued_at_epoch bigint,
  p_nonce uuid,
  p_signature text,
  p_payment_id uuid,
  p_amount_received integer
)
returns void
language plpgsql security definer
set search_path = ''
as $$
declare v_payment private.payments%rowtype; v_total integer;
begin
  perform private.assert_admin(p_admin, p_issued_at_epoch, p_nonce, p_signature, 'admin_verify_payment',
    jsonb_build_object('payment_id', p_payment_id, 'amount_received', p_amount_received));
  select * into v_payment from private.payments p where p.id = p_payment_id for update;
  if not found then raise exception using errcode = 'P0002', message = 'PAYMENT_NOT_FOUND'; end if;
  if v_payment.status <> 'pending' then raise exception using errcode = '40001', message = 'PAYMENT_ALREADY_DECIDED'; end if;
  if p_amount_received is distinct from v_payment.expected_amount then
    raise exception using errcode = '22023', message = 'AMOUNT_MISMATCH_REJECT_INSTEAD';
  end if;
  perform 1 from private.participants p join private.payment_reservations r on r.participant_id = p.id
    where r.payment_id = p_payment_id and r.released_at is null order by p.id for update;
  select coalesce(sum(r.amount), 0) into v_total from private.payment_reservations r where r.payment_id = p_payment_id and r.released_at is null;
  if v_total <> v_payment.expected_amount then raise exception using errcode = '23514', message = 'RESERVATION_TOTAL_MISMATCH'; end if;
  perform set_config('app.diq_verified_payment', p_payment_id::text, true);
  perform set_config('app.diq_payment_transition', 'verify:' || p_payment_id::text, true);
  insert into private.payment_allocations(payment_id, participant_id, amount)
  select r.payment_id, r.participant_id, r.amount from private.payment_reservations r
    where r.payment_id = p_payment_id and r.released_at is null order by r.participant_id;
  update private.payments set status = 'verified', amount_received = p_amount_received,
    decided_by = p_admin, decided_at = clock_timestamp() where id = p_payment_id;
  perform private.write_audit(p_admin, 'payment_verified', 'payment', p_payment_id::text,
    jsonb_build_object('amount_received', p_amount_received, 'allocated_participants', (v_total / v_payment.fee_snapshot)));
end;
$$;

create function private.admin_reject_payment(
  p_admin uuid,
  p_issued_at_epoch bigint,
  p_nonce uuid,
  p_signature text,
  p_payment_id uuid,
  p_reason text
)
returns void
language plpgsql security definer
set search_path = ''
as $$
declare v_status text; v_released integer;
begin
  perform private.assert_admin(p_admin, p_issued_at_epoch, p_nonce, p_signature, 'admin_reject_payment',
    jsonb_build_object('payment_id', p_payment_id, 'reason', p_reason));
  if btrim(coalesce(p_reason, '')) = '' then raise exception using errcode = '22023', message = 'REASON_REQUIRED'; end if;
  select p.status into v_status from private.payments p where p.id = p_payment_id for update;
  if not found then raise exception using errcode = 'P0002', message = 'PAYMENT_NOT_FOUND'; end if;
  if v_status <> 'pending' then raise exception using errcode = '40001', message = 'PAYMENT_ALREADY_DECIDED'; end if;
  perform 1 from private.participants p join private.payment_reservations r on r.participant_id = p.id
    where r.payment_id = p_payment_id and r.released_at is null order by p.id for update;
  update private.payment_reservations set released_at = clock_timestamp()
    where payment_id = p_payment_id and released_at is null;
  get diagnostics v_released = row_count;
  perform set_config('app.diq_payment_transition', 'reject:' || p_payment_id::text, true);
  update private.payments set status = 'rejected', reject_reason = btrim(p_reason),
    decided_by = p_admin, decided_at = clock_timestamp() where id = p_payment_id;
  perform private.write_audit(p_admin, 'payment_rejected', 'payment', p_payment_id::text,
    jsonb_build_object('reservation_count', v_released));
end;
$$;

create function private.admin_update_settings(
  p_admin uuid,
  p_issued_at_epoch bigint,
  p_nonce uuid,
  p_signature text,
  p_event_name text,
  p_tagline text,
  p_venue text,
  p_description text,
  p_contact_details text,
  p_registration_enabled boolean,
  p_registration_opens_at timestamptz
)
returns jsonb
language plpgsql security definer
set search_path = ''
as $$
declare v_settings private.event_settings%rowtype;
begin
  perform private.assert_admin(p_admin, p_issued_at_epoch, p_nonce, p_signature, 'admin_update_settings',
    jsonb_build_object('event_name', p_event_name, 'tagline', p_tagline, 'venue', p_venue,
      'description', p_description, 'contact_details', p_contact_details,
      'registration_enabled', p_registration_enabled,
      'registration_opens_at', case when p_registration_opens_at is null then null else
        to_char(p_registration_opens_at at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.US"Z"') end));
  if btrim(coalesce(p_event_name, '')) = '' then raise exception using errcode = '22023', message = 'EVENT_NAME_REQUIRED'; end if;
  if p_registration_opens_at is not null and p_registration_opens_at >= timestamptz '2026-12-02 13:30:00+05:30' then
    raise exception using errcode = '22023', message = 'OPENING_MUST_PRECEDE_DEADLINE';
  end if;
  update private.event_settings set event_name = btrim(p_event_name), tagline = coalesce(p_tagline, ''),
    venue = coalesce(p_venue, ''), description = coalesce(p_description, ''), contact_details = coalesce(p_contact_details, ''),
    registration_enabled = p_registration_enabled, registration_opens_at = p_registration_opens_at, updated_by = p_admin
    where singleton = true returning * into v_settings;
  return jsonb_build_object('event_name', v_settings.event_name, 'tagline', v_settings.tagline,
    'event_starts_at', v_settings.event_starts_at, 'registration_enabled', v_settings.registration_enabled,
    'registration_opens_at', v_settings.registration_opens_at, 'registration_deadline', v_settings.registration_deadline,
    'fee_amount', v_settings.fee_amount, 'venue', v_settings.venue, 'description', v_settings.description,
    'contact_details', v_settings.contact_details, 'upi_payee_id', v_settings.upi_payee_id);
end;
$$;

create function private.admin_update_upi_payee(
  p_admin uuid, p_issued_at_epoch bigint, p_nonce uuid, p_signature text,
  p_upi_payee_id text
)
returns void
language plpgsql security definer
set search_path = ''
as $$
begin
  perform private.assert_admin(p_admin, p_issued_at_epoch, p_nonce, p_signature,
    'admin_update_upi_payee', jsonb_build_object('upi_payee_id', p_upi_payee_id));
  update private.event_settings
    set upi_payee_id = nullif(btrim(p_upi_payee_id), ''), updated_by = p_admin
    where singleton = true;
end;
$$;

create function private.admin_get_overview(
  p_admin uuid,
  p_issued_at_epoch bigint,
  p_nonce uuid,
  p_signature text
)
returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
begin
  perform private.assert_admin(p_admin, p_issued_at_epoch, p_nonce, p_signature, 'admin_get_overview', '{}'::jsonb);
  return jsonb_build_object(
    'registered_participants', (select count(*) from private.registrations r where r.status = 'registered'),
    'pending_payments', (select count(*) from private.payments p where p.status = 'pending'),
    'verified_payments', (select count(*) from private.payments p where p.status = 'verified'),
    'unresolved_identity_conflicts', (select count(*) from private.identity_conflicts c where c.status = 'open'),
    'participants_covered', (select count(*) from private.payment_allocations),
    'activities', coalesce((select jsonb_object_agg(x.activity_code, x.participant_count)
      from (select ra.activity_code, count(*) as participant_count
        from private.registration_activities ra
        join private.registrations r on r.id = ra.registration_id and r.status = 'registered'
        group by ra.activity_code) x), '{}'::jsonb)
  );
end;
$$;

create function private.admin_list_registrations(
  p_admin uuid,
  p_issued_at_epoch bigint,
  p_nonce uuid,
  p_signature text,
  p_search text default null,
  p_department text default null,
  p_year text default null,
  p_activity_code text default null,
  p_limit integer default 100,
  p_offset integer default 0
)
returns setof jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
begin
  perform private.assert_admin(p_admin, p_issued_at_epoch, p_nonce, p_signature, 'admin_list_registrations',
    jsonb_build_object('search', p_search, 'department', p_department, 'year', p_year,
      'activity_code', p_activity_code, 'limit', p_limit, 'offset', p_offset));
  if p_limit < 1 or p_limit > 250 or p_offset < 0 or
     (p_activity_code is not null and p_activity_code not in ('game', 'hunt', 'react')) then
    raise exception using errcode = '22023', message = 'INVALID_FILTER';
  end if;
  return query
  select jsonb_build_object(
    'registration_id', r.id,
    'registration_code', r.registration_code,
    'status', r.status,
    'registered_at', r.created_at,
    'admission_number', r.admission_number,
    'participant_id', p.id,
    'full_name', p.full_name,
    'mobile', p.mobile,
    'email', p.email,
    'department', p.department,
    'year', p.year,
    'activities', coalesce((select jsonb_agg(ra.activity_code order by ra.activity_code) from private.registration_activities ra where ra.registration_id = r.id), '[]'::jsonb),
    'team', (select jsonb_build_object('id', t.id, 'name', t.team_name, 'status', t.status,
      'members', (select jsonb_agg(jsonb_build_object('participant_id', mp.id, 'full_name', mp.full_name, 'mobile', mp.mobile, 'is_leader', tm.is_leader) order by tm.is_leader desc, mp.full_name)
        from private.team_members tm join private.participants mp on mp.id = tm.participant_id where tm.team_id = t.id))
      from private.team_members own join private.treasure_hunt_teams t on t.id = own.team_id where own.participant_id = p.id),
    'payment_status', case
      when exists(select 1 from private.payment_allocations a where a.participant_id = p.id) then 'covered'
      when exists(select 1 from private.payment_reservations pr join private.payments pay on pay.id = pr.payment_id where pr.participant_id = p.id and pr.released_at is null and pay.status = 'pending') then 'pending'
      when exists(select 1 from private.payment_reservations pr join private.payments pay on pay.id = pr.payment_id where pr.participant_id = p.id and pay.status = 'rejected') then 'rejected'
      else 'unpaid' end
  )
  from private.registrations r join private.participants p on p.id = r.participant_id
  where r.status = 'registered'
    and (p_search is null or p.full_name_norm like '%' || private.normalize_name(p_search) || '%' or coalesce(r.admission_number, '') ilike '%' || btrim(p_search) || '%')
    and (p_department is null or p.department = p_department)
    and (p_year is null or p.year = p_year)
    and (p_activity_code is null or exists(select 1 from private.registration_activities ra where ra.registration_id = r.id and ra.activity_code = p_activity_code))
  order by r.created_at desc, r.id
  limit p_limit offset p_offset;
end;
$$;

create function private.admin_get_registration(p_admin uuid, p_issued_at_epoch bigint, p_nonce uuid, p_signature text, p_registration_id uuid)
returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
begin
  perform private.assert_admin(p_admin, p_issued_at_epoch, p_nonce, p_signature, 'admin_get_registration',
    jsonb_build_object('registration_id', p_registration_id));
  return (select jsonb_build_object(
    'registration_id', r.id, 'registration_code', r.registration_code, 'status', r.status,
    'registered_at', r.created_at, 'admission_number', r.admission_number,
    'participant_id', p.id, 'full_name', p.full_name, 'mobile', p.mobile, 'email', p.email,
    'department', p.department, 'year', p.year,
    'activities', coalesce((select jsonb_agg(ra.activity_code order by ra.activity_code) from private.registration_activities ra where ra.registration_id = r.id), '[]'::jsonb),
    'team', (select jsonb_build_object('id', t.id, 'name', t.team_name, 'status', t.status,
      'members', (select jsonb_agg(jsonb_build_object('participant_id', mp.id, 'full_name', mp.full_name, 'mobile', mp.mobile, 'is_leader', tm.is_leader) order by tm.is_leader desc, mp.full_name)
        from private.team_members tm join private.participants mp on mp.id = tm.participant_id where tm.team_id = t.id))
      from private.team_members own join private.treasure_hunt_teams t on t.id = own.team_id where own.participant_id = p.id),
    'payment_status', case
      when exists(select 1 from private.payment_allocations a where a.participant_id = p.id) then 'covered'
      when exists(select 1 from private.payment_reservations pr join private.payments pay on pay.id = pr.payment_id where pr.participant_id = p.id and pr.released_at is null and pay.status = 'pending') then 'pending'
      when exists(select 1 from private.payment_reservations pr join private.payments pay on pay.id = pr.payment_id where pr.participant_id = p.id and pay.status = 'rejected') then 'rejected'
      else 'unpaid' end
  ) from private.registrations r join private.participants p on p.id = r.participant_id where r.id = p_registration_id);
end;
$$;

create function private.admin_update_registration(
  p_admin uuid,
  p_issued_at_epoch bigint,
  p_nonce uuid,
  p_signature text,
  p_registration_id uuid,
  p_full_name text,
  p_mobile text,
  p_email text,
  p_department text,
  p_year text,
  p_admission_number text,
  p_activity_codes text[]
)
returns jsonb
language plpgsql security definer
set search_path = ''
as $$
declare v_reg private.registrations%rowtype; v_participant private.participants%rowtype; v_mobile text; v_name text; v_code text;
begin
  perform private.assert_admin(p_admin, p_issued_at_epoch, p_nonce, p_signature, 'admin_update_registration',
    jsonb_build_object('registration_id', p_registration_id, 'full_name', p_full_name, 'mobile', p_mobile,
      'email', p_email, 'department', p_department, 'year', p_year,
      'admission_number', p_admission_number, 'activity_codes', to_jsonb(p_activity_codes)));
  select * into v_reg from private.registrations r where r.id = p_registration_id for update;
  if not found then raise exception using errcode = 'P0002', message = 'REGISTRATION_NOT_FOUND'; end if;
  if v_reg.status <> 'registered' then raise exception using errcode = '55000', message = 'REGISTRATION_NOT_ACTIVE'; end if;
  select * into v_participant from private.participants p where p.id = v_reg.participant_id for update;
  v_mobile := private.normalize_mobile(p_mobile); v_name := private.normalize_name(p_full_name);
  if v_mobile is null or v_name = '' or coalesce(array_length(p_activity_codes, 1), 0) < 1 or
     exists(select 1 from unnest(p_activity_codes) as u(code) where u.code is null or u.code not in ('game', 'hunt', 'react')) then
    raise exception using errcode = '22023', message = 'INVALID_REGISTRATION';
  end if;
  if exists(select 1 from private.participants p where p.mobile = v_mobile and p.id <> v_participant.id) then
    insert into private.identity_conflicts(kind, context, participant_id, submitted_name, submitted_mobile)
    values ('identity_collision', 'admin_edit', v_participant.id, btrim(p_full_name), v_mobile);
    return jsonb_build_object('ok', false, 'code', 'IDENTITY_REQUIRES_REVIEW');
  end if;
  if ('hunt' = any(p_activity_codes)) is distinct from exists(select 1 from private.team_members m join private.treasure_hunt_teams t on t.id = m.team_id and t.status = 'active' where m.participant_id = v_participant.id) then
    raise exception using errcode = '23514', message = 'HUNT_SELECTION_REQUIRES_ACTIVE_TEAM';
  end if;
  if exists(select 1 from unnest(p_activity_codes) as u(code) where not exists(select 1 from private.registration_activities ra where ra.registration_id = v_reg.id and ra.activity_code = u.code)) then
    perform private.require_registration_open();
  end if;
  update private.participants set full_name = btrim(p_full_name), mobile = v_mobile,
    email = nullif(btrim(p_email), ''), department = coalesce(btrim(p_department), ''), year = coalesce(btrim(p_year), ''), updated_at = clock_timestamp()
    where id = v_participant.id;
  update private.registrations set admission_number = nullif(btrim(p_admission_number), '') where id = v_reg.id;
  delete from private.registration_activities ra where ra.registration_id = v_reg.id and not (ra.activity_code = any(p_activity_codes));
  insert into private.registration_activities(registration_id, activity_code)
    select v_reg.id, u.code from unnest(p_activity_codes) as u(code) on conflict do nothing;
  perform private.write_audit(p_admin, 'registration_updated', 'registration', p_registration_id::text,
    jsonb_build_object('identity_changed', v_mobile is distinct from v_participant.mobile or v_name is distinct from v_participant.full_name_norm,
      'activities_changed', true));
  select r.registration_code into v_code from private.registrations r where r.id = p_registration_id;
  return jsonb_build_object('ok', true, 'registration_id', p_registration_id, 'registration_code', v_code);
end;
$$;

create function private.admin_cancel_registration(p_admin uuid, p_issued_at_epoch bigint, p_nonce uuid, p_signature text, p_registration_id uuid)
returns void
language plpgsql security definer
set search_path = ''
as $$
declare v_reg private.registrations%rowtype; v_team uuid;
begin
  perform private.assert_admin(p_admin, p_issued_at_epoch, p_nonce, p_signature, 'admin_cancel_registration',
    jsonb_build_object('registration_id', p_registration_id));
  select * into v_reg from private.registrations r where r.id = p_registration_id for update;
  if not found then raise exception using errcode = 'P0002', message = 'REGISTRATION_NOT_FOUND'; end if;
  if v_reg.status = 'cancelled' then raise exception using errcode = '40001', message = 'REGISTRATION_ALREADY_CANCELLED'; end if;
  if exists(select 1 from private.payment_reservations pr join private.payments pay on pay.id = pr.payment_id where pr.participant_id = v_reg.participant_id and pr.released_at is null and pay.status = 'pending') then
    raise exception using errcode = '55000', message = 'PENDING_PAYMENT_MUST_BE_DECIDED_FIRST';
  end if;
  select m.team_id into v_team from private.team_members m join private.treasure_hunt_teams t on t.id = m.team_id and t.status = 'active' where m.participant_id = v_reg.participant_id;
  perform 1 from private.participants p where p.id in (
    select v_reg.participant_id union select tm.participant_id from private.team_members tm where tm.team_id = v_team
  ) order by p.id for update;
  if exists(select 1 from private.payment_reservations pr join private.payments pay on pay.id = pr.payment_id where pr.participant_id in (
       select v_reg.participant_id union select tm.participant_id from private.team_members tm where tm.team_id = v_team
     ) and pr.released_at is null and pay.status = 'pending') then
    raise exception using errcode = '55000', message = 'PENDING_PAYMENT_MUST_BE_DECIDED_FIRST';
  end if;
  if v_team is not null then
    update private.treasure_hunt_teams set status = 'dissolved', dissolved_at = clock_timestamp(), dissolved_by = p_admin where id = v_team;
    delete from private.registration_activities ra where ra.activity_code = 'hunt' and ra.registration_id in (
      select r.id from private.registrations r join private.team_members m on m.participant_id = r.participant_id where m.team_id = v_team
    );
  end if;
  update private.registrations set status = 'cancelled', cancelled_at = clock_timestamp(), cancelled_by = p_admin where id = p_registration_id;
  perform private.write_audit(p_admin, 'registration_cancelled', 'registration', p_registration_id::text,
    jsonb_build_object('team_dissolved', v_team is not null));
end;
$$;

create function private.admin_list_payments(p_admin uuid, p_issued_at_epoch bigint, p_nonce uuid, p_signature text, p_status text default 'pending', p_limit integer default 100, p_offset integer default 0)
returns setof jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
begin
  perform private.assert_admin(p_admin, p_issued_at_epoch, p_nonce, p_signature, 'admin_list_payments',
    jsonb_build_object('status', p_status, 'limit', p_limit, 'offset', p_offset));
  if p_status not in ('pending', 'verified', 'rejected', 'all') or p_limit < 1 or p_limit > 250 or p_offset < 0 then
    raise exception using errcode = '22023', message = 'INVALID_FILTER';
  end if;
  return query
  select jsonb_build_object('payment_id', pay.id, 'status', pay.status,
    'payer', jsonb_build_object('participant_id', payer.id, 'full_name', payer.full_name, 'mobile', payer.mobile),
    'team_id', pay.team_id, 'utr_reference', pay.utr_value, 'expected_amount', pay.expected_amount, 'amount_received', pay.amount_received,
    'submitted_at', pay.submitted_at, 'decided_at', pay.decided_at, 'decided_by', pay.decided_by,
    'reject_reason', pay.reject_reason,
    'allocations', coalesce((select jsonb_agg(jsonb_build_object('participant_id', pr.participant_id, 'full_name', p.full_name,
        'reserved_amount', pr.amount, 'allocated_amount', a.amount) order by p.full_name)
      from private.payment_reservations pr join private.participants p on p.id = pr.participant_id
      left join private.payment_allocations a on a.payment_id = pr.payment_id and a.participant_id = pr.participant_id
      where pr.payment_id = pay.id), '[]'::jsonb))
  from private.payments pay join private.participants payer on payer.id = pay.payer_participant_id
  where p_status = 'all' or pay.status = p_status
  order by pay.submitted_at desc, pay.id limit p_limit offset p_offset;
end;
$$;

create function private.admin_list_identity_conflicts(p_admin uuid, p_issued_at_epoch bigint, p_nonce uuid, p_signature text, p_status text default 'open', p_limit integer default 100, p_offset integer default 0)
returns setof jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
begin
  perform private.assert_admin(p_admin, p_issued_at_epoch, p_nonce, p_signature, 'admin_list_identity_conflicts',
    jsonb_build_object('status', p_status, 'limit', p_limit, 'offset', p_offset));
  if p_status not in ('open', 'resolved', 'all') or p_limit < 1 or p_limit > 250 or p_offset < 0 then
    raise exception using errcode = '22023', message = 'INVALID_FILTER';
  end if;
  return query select jsonb_build_object('id', c.id, 'occurred_at', c.occurred_at, 'kind', c.kind, 'context', c.context,
    'participant_id', c.participant_id, 'submitted_name', c.submitted_name, 'submitted_mobile', c.submitted_mobile,
    'status', c.status, 'resolution', c.resolution, 'resolved_to_participant_id', c.resolved_to_participant_id,
    'resolved_by', c.resolved_by, 'resolved_at', c.resolved_at)
  from private.identity_conflicts c where p_status = 'all' or c.status = p_status
  order by c.occurred_at desc, c.id limit p_limit offset p_offset;
end;
$$;

create function private.admin_resolve_identity_conflict(
  p_admin uuid,
  p_issued_at_epoch bigint,
  p_nonce uuid,
  p_signature text,
  p_conflict_id bigint,
  p_resolution text,
  p_resolved_to_participant_id uuid default null
)
returns void
language plpgsql security definer
set search_path = ''
as $$
declare v_conflict private.identity_conflicts%rowtype;
begin
  perform private.assert_admin(p_admin, p_issued_at_epoch, p_nonce, p_signature, 'admin_resolve_identity_conflict',
    jsonb_build_object('conflict_id', p_conflict_id, 'resolution', p_resolution,
      'resolved_to_participant_id', p_resolved_to_participant_id));
  if p_resolution not in ('confirmed_distinct', 'reviewed_same_person', 'dismissed') then
    raise exception using errcode = '22023', message = 'INVALID_RESOLUTION';
  end if;
  select * into v_conflict from private.identity_conflicts c where c.id = p_conflict_id for update;
  if not found then raise exception using errcode = 'P0002', message = 'CONFLICT_NOT_FOUND'; end if;
  if v_conflict.status <> 'open' then raise exception using errcode = '40001', message = 'CONFLICT_ALREADY_RESOLVED'; end if;
  if p_resolution = 'reviewed_same_person' and p_resolved_to_participant_id is null then
    raise exception using errcode = '22023', message = 'MATCH_TARGET_REQUIRED';
  end if;
  if p_resolution <> 'reviewed_same_person' and p_resolved_to_participant_id is not null then
    raise exception using errcode = '22023', message = 'MATCH_TARGET_NOT_ALLOWED';
  end if;
  if p_resolved_to_participant_id is not null and not exists(select 1 from private.participants p where p.id = p_resolved_to_participant_id) then
    raise exception using errcode = '22023', message = 'MATCH_TARGET_NOT_FOUND';
  end if;
  update private.identity_conflicts set status = 'resolved', resolution = p_resolution,
    resolved_to_participant_id = p_resolved_to_participant_id, resolved_by = p_admin, resolved_at = clock_timestamp()
    where id = p_conflict_id;
  -- This records a human decision only. It never merges, renames, overwrites,
  -- or reassigns participant or payment records.
  perform private.write_audit(p_admin, 'identity_conflict_resolved', 'identity_conflict', p_conflict_id::text,
    jsonb_build_object('resolution', p_resolution, 'target_record_supplied', p_resolved_to_participant_id is not null));
end;
$$;

-- Proposed retention rule: retain conflict PII while open, then anonymize the
-- submitted name/mobile 90 days after resolution. The conflict decision and
-- queue metadata remain for audit; this function is an explicit admin action,
-- not an automatic schedule. Audit details contain counts only, never PII.
create function private.admin_purge_identity_conflict_pii(
  p_admin uuid, p_issued_at_epoch bigint, p_nonce uuid, p_signature text
)
returns integer
language plpgsql security definer
set search_path = ''
as $$
declare v_count integer; v_cutoff timestamptz := clock_timestamp() - interval '90 days';
begin
  perform private.assert_admin(p_admin, p_issued_at_epoch, p_nonce, p_signature,
    'admin_purge_identity_conflict_pii', '{}'::jsonb);
  update private.identity_conflicts
    set submitted_name = null, submitted_mobile = null
    where status = 'resolved' and resolved_at < v_cutoff
      and (submitted_name is not null or submitted_mobile is not null);
  get diagnostics v_count = row_count;
  perform private.write_audit(p_admin, 'identity_conflict_pii_purged', 'identity_conflict', null,
    jsonb_build_object('records_anonymized', v_count, 'retention_days', 90));
  return v_count;
end;
$$;

create function private.cleanup_rate_limits()
returns integer
language plpgsql security definer
set search_path = ''
as $$
declare v_deleted integer;
begin
  delete from private.rate_limits where window_start < clock_timestamp() - interval '2 days';
  get diagnostics v_deleted = row_count;
  delete from private.admin_proof_nonces where used_at < clock_timestamp() - interval '2 days';
  return v_deleted;
end;
$$;

-- =====================================================================
-- RLS and grants
-- =====================================================================

do $$
declare r record;
begin
  for r in select tablename from pg_tables where schemaname = 'private' loop
    execute format('alter table private.%I enable row level security', r.tablename);
    execute format('revoke all on table private.%I from public, anon, authenticated, service_role', r.tablename);
  end loop;
end;
$$;

revoke all on all sequences in schema private from public, anon, authenticated, service_role;
revoke execute on all functions in schema private from public, anon, authenticated, service_role;
revoke all on schema private from public, anon, authenticated, service_role;

-- Also clear any stale privileges if restricted login roles pre-exist.
do $$
declare r record;
begin
  for r in select rolname from pg_roles where rolname in ('app_server', 'app_admin') loop
    execute format('revoke all privileges on all tables in schema private from %I', r.rolname);
    execute format('revoke all privileges on all sequences in schema private from %I', r.rolname);
    execute format('revoke execute on all functions in schema private from %I', r.rolname);
    execute format('revoke all on schema private from %I', r.rolname);
  end loop;
end;
$$;

-- RLS intentionally has no policies. Student and admin access is exclusively
-- through the security-definer functions below. No Data API table grants exist.
-- A fresh installation must provision app_server and app_admin separately.
do $$
begin
  if exists (select 1 from pg_roles where rolname = 'app_server') then
    execute 'grant usage on schema private to app_server';
    execute 'grant execute on function private.get_event_snapshot() to app_server';
    execute 'grant execute on function private.register_participant(text,text,text,text,text,text,text[],text,text,text,jsonb) to app_server';
    execute 'grant execute on function private.create_treasure_hunt_team(text,text,text,jsonb,text,text) to app_server';
    execute 'grant execute on function private.identify_second_team_member(text,text,text,text) to app_server';
    execute 'grant execute on function private.lookup_participant_status(text,text,text,text) to app_server';
    execute 'grant execute on function private.quote_fee(text,text,text,text) to app_server';
    execute 'grant execute on function private.submit_payment(text,text,text,text,text,text) to app_server';
  end if;
  if exists (select 1 from pg_roles where rolname = 'app_admin') then
    execute 'grant usage on schema private to app_admin';
    execute 'grant execute on function private.get_event_snapshot() to app_admin';
    execute 'grant execute on function private.admin_verify_payment(uuid,bigint,uuid,text,uuid,integer) to app_admin';
    execute 'grant execute on function private.admin_reject_payment(uuid,bigint,uuid,text,uuid,text) to app_admin';
    execute 'grant execute on function private.admin_update_settings(uuid,bigint,uuid,text,text,text,text,text,text,boolean,timestamp with time zone) to app_admin';
    execute 'grant execute on function private.admin_proof_message(uuid,bigint,uuid,text,jsonb) to app_admin';
    execute 'grant execute on function private.admin_update_upi_payee(uuid,bigint,uuid,text,text) to app_admin';
    execute 'grant execute on function private.admin_get_overview(uuid,bigint,uuid,text) to app_admin';
    execute 'grant execute on function private.admin_list_registrations(uuid,bigint,uuid,text,text,text,text,text,integer,integer) to app_admin';
    execute 'grant execute on function private.admin_get_registration(uuid,bigint,uuid,text,uuid) to app_admin';
    execute 'grant execute on function private.admin_update_registration(uuid,bigint,uuid,text,uuid,text,text,text,text,text,text,text[]) to app_admin';
    execute 'grant execute on function private.admin_cancel_registration(uuid,bigint,uuid,text,uuid) to app_admin';
    execute 'grant execute on function private.admin_list_payments(uuid,bigint,uuid,text,text,integer,integer) to app_admin';
    execute 'grant execute on function private.admin_list_identity_conflicts(uuid,bigint,uuid,text,text,integer,integer) to app_admin';
    execute 'grant execute on function private.admin_resolve_identity_conflict(uuid,bigint,uuid,text,bigint,text,uuid) to app_admin';
    execute 'grant execute on function private.admin_purge_identity_conflict_pii(uuid,bigint,uuid,text) to app_admin';
  end if;
end;
$$;

-- No EXECUTE privilege is given to service_role. It is not needed by either
-- student or admin traffic. No user is created or added to admin_profiles here.

commit;

-- =====================================================================
-- Manual setup notes (not statements to run as part of this migration)
-- =====================================================================
-- 1. After explicit approval, run digital-iq-roles-v4.sql before or after this
--    migration; run it again after this migration to apply its exact grant list.
--    Set distinct passwords interactively and store only in separate
--    Hyperdrive configurations. Do not grant membership in service_role.
-- 2. Cloudflare verifies each Supabase Auth JWT server-side (e.g. Auth getUser
--    or issuer/JWKS/signature/audience/expiry validation); never trust decoded
--    claims. Use the verified `sub` as p_admin and check the explicit
--    admin_profiles allowlist. Bind a route-constant operation name and the
--    exact JSON args expected by that RPC, call admin_proof_message, HMAC the
--    returned UTF-8 message with the separate 32-byte key, then call that RPC.
--    Claim each nonce in a strongly consistent Cloudflare Durable Object before
--    the RPC and never retry a proof. A DB exception rolls back the SQL nonce.
-- 3. PostgreSQL jsonb::text is the argument canonicalization contract. The
--    helper and RPC must receive the same JSON types/values; settings opening
--    time is null or UTC ISO text with six fractional digits. Include effective
--    defaults in list-operation args. Never let the browser choose operation.
-- 4. Keep table and sequence privileges empty. The role SQL grants only the
--    listed entry points; app_admin cannot read Auth tables or manage Auth.
-- 5. Create/confirm farismc563@gmail.com manually in Supabase Auth, disable
--    public signup, then manually insert its confirmed Auth user UUID into
--    private.admin_profiles using an owner-only SQL session. This file does
--    not create an Auth user or grant app_admin access to Auth management.
-- 6. Keep upi_payee_id NULL until the event owner supplies the real payee ID;
--    admin_update_upi_payee can set or clear it, and settings audit records a
--    changed flag without storing the value in the audit log.
-- 7. Provision Auth settings, Cloudflare secrets, Durable Object, rate-limit
--    HMAC keys, Hyperdrive bindings, and edge rate limits separately. Database
--    rate-limit writes roll back with uncaught SQL errors; they do not count
--    every failed attempt. No such settings/bindings are changed here.

-- END: NOT EXECUTED — NOT APPROVED
