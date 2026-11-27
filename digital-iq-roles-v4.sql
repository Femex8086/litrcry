-- DIGITAL IQ 2026 restricted Postgres roles
-- NOT EXECUTED — NOT APPROVED
--
-- Run as an approved database owner only after review. This script is safe to
-- run before or after digital-iq-schema-v4.sql. If run before the migration,
-- the migration's conditional grants apply when its functions are created;
-- run this script again after migration to apply the same explicit grant list.
--
-- Passwords are deliberately omitted. After approval, set distinct generated
-- passwords interactively in psql with: \password app_server and
-- \password app_admin. Store them only in separate Cloudflare Hyperdrive
-- configurations. Do not put credentials in source, SQL history, or browser JS.

begin;

do $$
begin
  if not exists (select 1 from pg_roles where rolname = 'app_server') then
    execute 'create role app_server login nosuperuser nocreatedb nocreaterole noinherit noreplication nobypassrls connection limit 20';
  else
    execute 'alter role app_server with login nosuperuser nocreatedb nocreaterole noinherit noreplication nobypassrls connection limit 20';
  end if;
  if not exists (select 1 from pg_roles where rolname = 'app_admin') then
    execute 'create role app_admin login nosuperuser nocreatedb nocreaterole noinherit noreplication nobypassrls connection limit 5';
  else
    execute 'alter role app_admin with login nosuperuser nocreatedb nocreaterole noinherit noreplication nobypassrls connection limit 5';
  end if;
end;
$$;

alter role app_server set search_path = pg_catalog;
alter role app_admin set search_path = pg_catalog;
grant connect on database postgres to app_server, app_admin;

-- Remove any prior direct grants. Neither login has table/sequence access.
revoke all privileges on database postgres from app_server, app_admin;
grant connect on database postgres to app_server, app_admin;
do $$
begin
  if exists (select 1 from pg_namespace where nspname = 'private') then
    revoke all on schema private from app_server, app_admin;
    revoke all privileges on all tables in schema private from public, app_server, app_admin;
    revoke all privileges on all sequences in schema private from public, app_server, app_admin;
    revoke execute on all functions in schema private from public, app_server, app_admin;
    grant usage on schema private to app_server, app_admin;
  end if;
end;
$$;
revoke all on schema auth from app_server, app_admin;

-- Regrant only approved entry points that exist. Missing routines are skipped,
-- so this exact script can run before the schema migration and again after it.
do $$
declare f text;
begin
  foreach f in array array[
    'private.get_event_snapshot()',
    'private.register_participant(text,text,text,text,text,text,text[],text,text,text,jsonb)',
    'private.create_treasure_hunt_team(text,text,text,jsonb,text,text)',
    'private.identify_second_team_member(text,text,text,text)',
    'private.lookup_participant_status(text,text,text,text)',
    'private.quote_fee(text,text,text,text)',
    'private.submit_payment(text,text,text,text,text,text)'
  ] loop
    if to_regprocedure(f) is not null then
      execute format('grant execute on function %s to app_server', to_regprocedure(f));
    end if;
  end loop;

  foreach f in array array[
    'private.get_event_snapshot()',
    'private.admin_proof_message(uuid,bigint,uuid,text,jsonb)',
    'private.admin_verify_payment(uuid,bigint,uuid,text,uuid,integer)',
    'private.admin_reject_payment(uuid,bigint,uuid,text,uuid,text)',
    'private.admin_update_settings(uuid,bigint,uuid,text,text,text,text,text,text,boolean,timestamp with time zone)',
    'private.admin_update_upi_payee(uuid,bigint,uuid,text,text)',
    'private.admin_get_overview(uuid,bigint,uuid,text)',
    'private.admin_list_registrations(uuid,bigint,uuid,text,text,text,text,text,integer,integer)',
    'private.admin_get_registration(uuid,bigint,uuid,text,uuid)',
    'private.admin_update_registration(uuid,bigint,uuid,text,uuid,text,text,text,text,text,text,text[])',
    'private.admin_cancel_registration(uuid,bigint,uuid,text,uuid)',
    'private.admin_list_payments(uuid,bigint,uuid,text,text,integer,integer)',
    'private.admin_list_identity_conflicts(uuid,bigint,uuid,text,text,integer,integer)',
    'private.admin_resolve_identity_conflict(uuid,bigint,uuid,text,bigint,text,uuid)',
    'private.admin_purge_identity_conflict_pii(uuid,bigint,uuid,text)'
  ] loop
    if to_regprocedure(f) is not null then
      execute format('grant execute on function %s to app_admin', to_regprocedure(f));
    end if;
  end loop;
end;
$$;

commit;

-- END: NOT EXECUTED — NOT APPROVED
