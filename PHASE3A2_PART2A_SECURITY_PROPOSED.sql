-- REVIEW ONLY. Run as the audited database/object owner after approval and
-- confirmation that no legacy consumer still needs public Data API access.
BEGIN;
SET LOCAL lock_timeout = '5s';

DO $preflight$
BEGIN
    IF current_user <> 'postgres' THEN
        RAISE EXCEPTION 'Run as the reviewed postgres object owner';
    END IF;
    IF (SELECT count(*) FROM pg_class
        WHERE relnamespace = 'public'::regnamespace AND relkind IN ('r','p','v','m','f')) <> 23
       OR (SELECT count(*) FROM pg_class
           WHERE relnamespace = 'public'::regnamespace AND relkind = 'S') <> 14
       OR EXISTS (SELECT 1 FROM pg_proc WHERE pronamespace = 'public'::regnamespace)
       OR EXISTS (SELECT 1 FROM pg_policies WHERE schemaname = 'public') THEN
        RAISE EXCEPTION 'Public schema differs from the audited inventory. Review dependencies again.';
    END IF;
END
$preflight$;

-- Provision a separate server-only LOGIN after approval and grant it this role.
-- This migration does not replace or edit the currently configured credential.
CREATE ROLE oneledger_api NOLOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION NOBYPASSRLS;
GRANT USAGE ON SCHEMA public TO oneledger_api;

-- The entire audited public schema is OneLedger-owned. Keep platform schemas,
-- including auth, storage, and graphql_public, outside this migration.
REVOKE ALL PRIVILEGES ON ALL TABLES IN SCHEMA public FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL PRIVILEGES ON ALL SEQUENCES IN SCHEMA public FROM PUBLIC, anon, authenticated, service_role;
REVOKE USAGE ON SCHEMA public FROM PUBLIC, anon, authenticated, service_role;
ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public
    REVOKE ALL PRIVILEGES ON TABLES FROM anon, authenticated, service_role;
ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public
    REVOKE ALL PRIVILEGES ON SEQUENCES FROM anon, authenticated, service_role;
ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public
    REVOKE EXECUTE ON FUNCTIONS FROM anon, authenticated, service_role;

DO $rls$
DECLARE
    table_name text;
BEGIN
    FOREACH table_name IN ARRAY ARRAY[
        'access_audit', 'account_audit', 'corporate_accounts', 'entity_access',
        'erp_modernization', 'erp_modernization_audit', 'import_audit', 'import_batches',
        'import_lines', 'journal_audit', 'journal_batches', 'journal_lines',
        'ledger_links', 'oneledger_account_audit', 'oneledger_recovery_requests',
        'oneledger_reset_tokens', 'period_locks', 'recovery_requests', 'subsidiaries',
        'subsidiary_audit', 'tier_account_mappings', 'transactions', 'users'
    ] LOOP
        EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY', table_name);
    END LOOP;
END
$rls$;

-- Current FastAPI SQL. Employee roles and entity scope are checked by FastAPI,
-- because OneLedger sessions are separate from Supabase Auth JWTs.
GRANT SELECT (username, salt, password_hash, role, status, email, full_name, requested_at),
      INSERT (username, salt, password_hash, role, email, full_name, status, requested_at),
      UPDATE (status, role, reviewed_by, reviewed_at, salt, password_hash)
ON public.users TO oneledger_api;
CREATE POLICY oneledger_api_users_read ON public.users FOR SELECT TO oneledger_api USING (true);
CREATE POLICY oneledger_api_users_request ON public.users FOR INSERT TO oneledger_api
    WITH CHECK (status = 'pending' AND role = 'viewer');
CREATE POLICY oneledger_api_users_update ON public.users FOR UPDATE TO oneledger_api
    USING (true) WITH CHECK (true);

GRANT SELECT (username, entity_id), INSERT (username, entity_id, granted_by, granted_at), DELETE
ON public.entity_access TO oneledger_api;
CREATE POLICY oneledger_api_access_read ON public.entity_access FOR SELECT TO oneledger_api USING (true);
CREATE POLICY oneledger_api_access_add ON public.entity_access FOR INSERT TO oneledger_api WITH CHECK (true);
CREATE POLICY oneledger_api_access_remove ON public.entity_access FOR DELETE TO oneledger_api USING (true);

GRANT SELECT, INSERT (email, username_hint), UPDATE (status, reviewed_by, reviewed_at)
ON public.oneledger_recovery_requests TO oneledger_api;
CREATE POLICY oneledger_api_recovery_read ON public.oneledger_recovery_requests FOR SELECT TO oneledger_api USING (true);
CREATE POLICY oneledger_api_recovery_request ON public.oneledger_recovery_requests FOR INSERT TO oneledger_api
    WITH CHECK (status = 'pending');
CREATE POLICY oneledger_api_recovery_issue ON public.oneledger_recovery_requests FOR UPDATE TO oneledger_api
    USING (status = 'pending') WITH CHECK (status = 'issued');

GRANT SELECT (token_hash, username, expires_at, used_at),
      INSERT (token_hash, username, expires_at, issued_by), UPDATE (used_at)
ON public.oneledger_reset_tokens TO oneledger_api;
CREATE POLICY oneledger_api_tokens_read ON public.oneledger_reset_tokens FOR SELECT TO oneledger_api USING (true);
CREATE POLICY oneledger_api_tokens_issue ON public.oneledger_reset_tokens FOR INSERT TO oneledger_api WITH CHECK (used_at IS NULL);
CREATE POLICY oneledger_api_tokens_consume ON public.oneledger_reset_tokens FOR UPDATE TO oneledger_api
    USING (used_at IS NULL) WITH CHECK (used_at IS NOT NULL);

GRANT INSERT (actor, username, action) ON public.oneledger_account_audit TO oneledger_api;
CREATE POLICY oneledger_api_account_audit_add ON public.oneledger_account_audit FOR INSERT TO oneledger_api WITH CHECK (true);
GRANT USAGE ON SEQUENCE public.oneledger_account_audit_audit_id_seq,
    public.oneledger_recovery_requests_request_id_seq TO oneledger_api;

GRANT SELECT ON public.subsidiaries, public.corporate_accounts, public.tier_account_mappings TO oneledger_api;
CREATE POLICY oneledger_api_registry_read ON public.subsidiaries FOR SELECT TO oneledger_api USING (true);
CREATE POLICY oneledger_api_corporate_accounts_read ON public.corporate_accounts FOR SELECT TO oneledger_api USING (true);
CREATE POLICY oneledger_api_mappings_read ON public.tier_account_mappings FOR SELECT TO oneledger_api USING (true);

DO $verify$
DECLARE
    gateway_role text;
BEGIN
    FOREACH gateway_role IN ARRAY ARRAY['anon','authenticated','service_role'] LOOP
        IF has_schema_privilege(gateway_role, 'public', 'USAGE') OR EXISTS (
            SELECT 1 FROM pg_class c
            WHERE c.relnamespace = 'public'::regnamespace
              AND ((c.relkind = 'r' AND (
                    has_table_privilege(gateway_role, c.oid, 'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER,MAINTAIN')
                    OR has_any_column_privilege(gateway_role, c.oid, 'SELECT,INSERT,UPDATE,REFERENCES')))
                  OR (c.relkind = 'S' AND has_sequence_privilege(gateway_role, c.oid, 'USAGE,SELECT,UPDATE')))
        ) THEN
            RAISE EXCEPTION '% retains direct or inherited access', gateway_role;
        END IF;
    END LOOP;
END
$verify$;

COMMIT;
