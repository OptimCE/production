-- ===========================================================================
-- The CRM grant matrix. Connected to crm_db, run on EVERY start.
--
-- This is the file that turns the "read-only CRM port" every annexe documents
-- into something the database enforces, rather than something the code
-- promises. Before consolidation every service reached crm_db as the superuser.
--
-- Eight roles reach crm_db without owning it:
--
--   allocation_key_svc          SELECT + audit
--   simulation_key_svc          SELECT + audit
--   news_board_svc              SELECT + audit + notifications
--   billing_svc                 SELECT + audit + notifications
--   administrative_document_svc SELECT + audit + notifications + its regulatory
--                               effects (regulatory_link_status, four columns)
--   live_data_svc               SELECT + audit (core/audit_log only; checked:
--                               no other statement reaches its CRM session)
--   signature_svc               SELECT + notifications, and NO audit: it keeps
--                               its own hash-chained evidence log in
--                               signature_local
--   notification_dispatch_svc   SELECT + the delivery loop, and nothing else
--
-- notification_dispatch_svc is the odd one out in both directions: it owns no
-- database at all, and it holds the only TABLE-wide UPDATE in crm_db. The one
-- other UPDATE is administrative_document_svc's, on four named columns of
-- regulatory_link_status.
-- ===========================================================================
\set ON_ERROR_STOP on

-- MUST run with current_user = crm_svc, for two separate reasons:
--
--   * ALTER DEFAULT PRIVILEGES with no FOR ROLE applies only to objects created
--     by the CURRENT role. Every CRM table is created by crm_svc — restored as
--     crm_svc, migrated by optimce-migrator as crm_svc, and written by
--     crm-backend as crm_svc. Attach the defaults to `postgres` instead and the
--     table tomorrow's migration adds arrives ungranted.
--
--   * "Ungranted" is SILENT here. The annexes' audit and notification writes run
--     inside a SAVEPOINT under a blanket `except Exception`, so a missing grant
--     does not raise: the business transaction commits, the API returns 200, and
--     the audit trail and every email vanish with only a log line. Verify with
--     postgres/verify/positive-writes.sh, never by watching for 500s.
SET ROLE crm_svc;

-- ---------------------------------------------------------------------------
-- Reads — blunt, deliberately.
--
-- The set of CRM tables an annexe SELECTs from changes with the code, and a
-- missing SELECT grant is a runtime failure in production. Blanket SELECT still
-- blocks every write, which is the actual risk this file exists to close.
--
-- USAGE ON SCHEMA public is load-bearing, not hygiene: crm_db's baseline schema
-- opens with DROP SCHEMA public CASCADE + CREATE SCHEMA public
-- (schemas/crm_db.sql:1), and a user-created schema carries NO privileges for
-- PUBLIC (unlike the historic initdb-created `public`). Without this line every
-- annexe fails its first query with "permission denied for schema public".
-- ---------------------------------------------------------------------------
GRANT USAGE ON SCHEMA public TO
    allocation_key_svc,
    simulation_key_svc,
    news_board_svc,
    billing_svc,
    administrative_document_svc,
    notification_dispatch_svc,
    live_data_svc,
    signature_svc;

-- Not retroactive is the whole reason this runs on EVERY start rather than once:
-- it covers tables that already existed when a role was added, and tables an
-- optimce-migrator release added between two `up`s.
--
-- Caveat worth knowing when reading the log: issued as crm_svc, this statement
-- emits a WARNING — not an error — for any table crm_svc does not own. A
-- "no privileges were granted for ..." line here means the migrator ran as
-- `postgres`; see 91-reown-crm.sql.
GRANT SELECT ON ALL TABLES IN SCHEMA public TO
    allocation_key_svc,
    simulation_key_svc,
    news_board_svc,
    billing_svc,
    administrative_document_svc,
    notification_dispatch_svc,
    live_data_svc,
    signature_svc;

ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT SELECT ON TABLES TO
    allocation_key_svc,
    simulation_key_svc,
    news_board_svc,
    billing_svc,
    administrative_document_svc,
    notification_dispatch_svc,
    live_data_svc,
    signature_svc;

-- ---------------------------------------------------------------------------
-- Writes — narrow, one row per verified call site, and every one of them
-- GUARDED on the table existing. That guard is not defensive programming; it is
-- forced by who owns this schema.
--
-- NOT ONE of the tables below is guaranteed present. schemas/crm_db.sql is the
-- v0 baseline for a FRESH database and now carries all of them, but the LIVE
-- production crm_db is whatever ghcr.io/optimce/migrator:main has made it —
-- audit_log arrived at schema_version 5, and the notification-delivery tables
-- have not reached this deployment line at all yet. The migrator is an external
-- image released independently of this repo.
--
-- A bare `GRANT INSERT ON audit_log` therefore aborts psql, trips `set -e` in
-- provision.sh, makes postgres-init exit non-zero, and leaves EVERY service
-- refusing to start behind `service_completed_successfully` — on any crm_db the
-- migrator has not populated yet. Hard grants would also deadlock disaster
-- recovery, because the tables cannot exist before the stack that creates them
-- can start.
--
-- So provisioning CONVERGES and verification ASSERTS. This file grants what is
-- there and says loudly what is not; postgres/verify/positive-writes.sh is the
-- hard gate that fails if a grant an annexe actually needs is missing.
--
-- AFTER ANY optimce-migrator RUN, RE-RUN postgres-init. New tables arrive
-- ungranted until it does. `docker-stack.sh restart` does it; so does
-- `docker compose --profile backend run --rm postgres-init`.
--
--   expected = true  -> absent means "the migrator has not run here yet",
--                       and anything else is a real problem. RAISE WARNING.
--   expected = false -> not on this release line yet. RAISE NOTICE. The grant
--                       lights up by itself the first time the table appears.
--
-- The sequence column is NULL where the primary key is GENERATED ALWAYS AS
-- IDENTITY (or, for email_suppression, the address itself): an identity column's
-- nextval is evaluated internally with the sequence ACL check skipped, so INSERT
-- on the table is sufficient. audit_log, notification and outbound_message are
-- BIGSERIAL — a plain `nextval(...)` default that DOES go through the normal ACL
-- check, so INSERT alone yields "permission denied for sequence ..." at first
-- write and never at deploy. positive-writes.sh proves that asymmetry rather
-- than assuming it.
--
-- Call sites, for the record:
--   audit_log                            core/audit_log/service.py, all six annexes
--                                        (not signature: its evidence log is its own).
--                                        An entry that may be retried carries an
--                                        idempotency_key and is inserted with
--                                        ON CONFLICT (idempotency_key) ... DO NOTHING
--                                        (administrative-document's outbox, crm schema
--                                        v28+). That reads the column, so it needs
--                                        SELECT on it besides INSERT: the blanket
--                                        SELECT above gives it. Were that SELECT ever
--                                        narrowed, keep
--                                        GRANT SELECT (idempotency_key) ON audit_log.
--   notification, outbound_message       core/notifications/, producers only
--                                        (signature since 2026-11-03: invitations,
--                                        reminders, completions)
--   regulatory_link_status INSERT +      administrative-document's effects port
--     UPDATE of its four effect columns  (ports/core_effects*.py): it opens an
--                                        episode and moves regulatory_status,
--                                        valid_from, valid_to, regulatory_ref with
--                                        INSERT ... ON CONFLICT DO UPDATE, which
--                                        needs exactly those columns plus SELECT.
--                                        Without them every effect write is
--                                        refused and procedures never go in force.
--                                        The episode's identity (community,
--                                        operation, subject, dossier of origin,
--                                        number of the stay: episode_no, crm schema
--                                        v27+, set by the INSERT only) stays
--                                        unwritable. GENERATED ALWAYS AS
--                                        IDENTITY: no sequence grant. The trigger
--                                        that aligns meter_data is SECURITY
--                                        DEFINER, so no meter_data grant either.
--                                        Arrives with crm schema v17+ (migrator).
--   outbound_message UPDATE              notification-dispatch's claim loop:
--                                        SELECT ... FOR UPDATE SKIP LOCKED needs
--                                        UPDATE in its own right, and the same
--                                        grant covers the CLAIMED/SENT/FAILED/
--                                        SUPPRESSED transitions and the reaper
--   email_suppression INSERT             notification-dispatch's bounce record
-- ---------------------------------------------------------------------------
DO $$
DECLARE
    ANNEXES   CONSTANT text := 'allocation_key_svc, simulation_key_svc, news_board_svc, billing_svc, administrative_document_svc, live_data_svc';
    PRODUCERS CONSTANT text := 'news_board_svc, billing_svc, administrative_document_svc, signature_svc';
    DISPATCH  CONSTANT text := 'notification_dispatch_svc';
    EFFECTS   CONSTANT text := 'administrative_document_svc';
    g                  record;
    missing            text[] := '{}';
BEGIN
    FOR g IN SELECT * FROM (VALUES
            ('audit_log',         'audit_log_id_seq',        'INSERT', ANNEXES,              true),
            ('notification',      'notification_id_seq',     'INSERT', PRODUCERS,            false),
            ('outbound_message',  'outbound_message_id_seq', 'INSERT', PRODUCERS,            false),
            ('outbound_message',  NULL,                      'UPDATE', DISPATCH,             false),
            ('email_suppression', NULL,                      'INSERT', DISPATCH,             false),
            -- A column-level privilege goes in `priv` whole: format('%s') pastes
            -- it in front of ON, which is exactly the GRANT syntax.
            ('regulatory_link_status', NULL,                 'INSERT', EFFECTS,              false),
            ('regulatory_link_status', NULL,
                'UPDATE (regulatory_status, valid_from, valid_to, regulatory_ref)', EFFECTS, false)
        ) AS v(tbl, seq, priv, grantees, expected)
    LOOP
        IF to_regclass('public.' || g.tbl) IS NULL THEN
            IF g.expected THEN
                -- One entry per table, not per grant: outbound_message and
                -- regulatory_link_status appear on two rows each and must not be
                -- reported twice.
                IF NOT (g.tbl = ANY (missing)) THEN
                    missing := missing || g.tbl;
                END IF;
            ELSE
                RAISE NOTICE '[30-crm-grants] public.% not on this release line — % grant skipped', g.tbl, g.priv;
            END IF;
            CONTINUE;
        END IF;

        EXECUTE format('GRANT %s ON public.%I TO %s', g.priv, g.tbl, g.grantees);

        IF g.seq IS NOT NULL AND to_regclass('public.' || g.seq) IS NOT NULL THEN
            EXECUTE format('GRANT USAGE ON SEQUENCE public.%I TO %s', g.seq, g.grantees);
        END IF;
    END LOOP;

    IF array_length(missing, 1) IS NOT NULL THEN
        RAISE WARNING '[30-crm-grants] expected CRM table(s) absent: %. Normal ONLY on a crm_db that optimce-migrator has not populated yet — run the migration profile, then re-run postgres-init. On a restored production database this means the restore is incomplete: STOP.',
            array_to_string(missing, ', ');
    END IF;
END $$;

-- allocation-key-generation wrote the keys it generated until 2026-12. They are now
-- saved by crm-backend (POST /keys), which evaluates them as any other key, so no
-- annexe writes a key any more. REVOKE, not just a missing GRANT: the privilege is
-- already in the databases provisioned before. Idempotent.
DO $$
BEGIN
    IF to_regclass('public.allocation_key') IS NOT NULL THEN
        REVOKE INSERT ON allocation_key, iteration, consumer FROM allocation_key_svc;
    END IF;
END $$;

RESET ROLE;

-- ---------------------------------------------------------------------------
-- What is deliberately NOT granted, because that is the point:
--
--   * No DELETE on anything. No service issues one against crm_db.
--   * No table-wide UPDATE for any annexe. The matrix holds two UPDATEs:
--     notification_dispatch_svc on outbound_message, and
--     administrative_document_svc on the four effect columns of
--     regulatory_link_status — never its identity columns, never another table.
--   * notification_dispatch_svc never inserts a notification, never inserts an
--     outbound_message, and never writes an audit row. It owns the delivery
--     loop and the bounce record, nothing else.
--   * No INSERT on allocation_key, community, app_user, member, meter, meter_data, document,
--     sharing_operation, municipality, ... for anyone but crm_svc.
--   * signature_svc writes no audit row and no domain row: its CRM writes are
--     notifications only.
--   * No CREATE on schema public for anyone but crm_svc — no annexe can run DDL
--     against the CRM.
--   * No role for keycloak: it is on a separate instance and cannot resolve a
--     route to this one.
--
-- TEMPORARY stays granted to PUBLIC (the default). It is reachable only by a
-- role that already has CONNECT, and a temp table in a private temp schema is
-- not a boundary violation.
-- ---------------------------------------------------------------------------
