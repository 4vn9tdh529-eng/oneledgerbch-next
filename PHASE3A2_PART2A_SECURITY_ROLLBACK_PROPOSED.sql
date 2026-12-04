-- REVIEW ONLY. Before rollback, point FastAPI back at the previously working
-- owner connection and revoke oneledger_api membership from the provisioned
-- backend LOGIN. Rollback deliberately restores the audited broad API grants.
-- Prefer a narrow compatibility grant for a confirmed legacy consumer.
BEGIN;
SET LOCAL lock_timeout = '5s';

DROP POLICY oneledger_api_users_read ON public.users;
DROP POLICY oneledger_api_users_request ON public.users;
DROP POLICY oneledger_api_users_update ON public.users;
DROP POLICY oneledger_api_access_read ON public.entity_access;
DROP POLICY oneledger_api_access_add ON public.entity_access;
DROP POLICY oneledger_api_access_remove ON public.entity_access;
DROP POLICY oneledger_api_recovery_read ON public.oneledger_recovery_requests;
DROP POLICY oneledger_api_recovery_request ON public.oneledger_recovery_requests;
DROP POLICY oneledger_api_recovery_issue ON public.oneledger_recovery_requests;
DROP POLICY oneledger_api_tokens_read ON public.oneledger_reset_tokens;
DROP POLICY oneledger_api_tokens_issue ON public.oneledger_reset_tokens;
DROP POLICY oneledger_api_tokens_consume ON public.oneledger_reset_tokens;
DROP POLICY oneledger_api_account_audit_add ON public.oneledger_account_audit;
DROP POLICY oneledger_api_registry_read ON public.subsidiaries;
DROP POLICY oneledger_api_corporate_accounts_read ON public.corporate_accounts;
DROP POLICY oneledger_api_mappings_read ON public.tier_account_mappings;
REVOKE SELECT (username, salt, password_hash, role, status, email, full_name, requested_at),
       INSERT (username, salt, password_hash, role, email, full_name, status, requested_at),
       UPDATE (status, role, reviewed_by, reviewed_at, salt, password_hash)
ON public.users FROM oneledger_api;
REVOKE SELECT (username, entity_id), INSERT (username, entity_id, granted_by, granted_at), DELETE
ON public.entity_access FROM oneledger_api;
REVOKE SELECT, INSERT (email, username_hint), UPDATE (status, reviewed_by, reviewed_at)
ON public.oneledger_recovery_requests FROM oneledger_api;
REVOKE SELECT (token_hash, username, expires_at, used_at),
       INSERT (token_hash, username, expires_at, issued_by), UPDATE (used_at)
ON public.oneledger_reset_tokens FROM oneledger_api;
REVOKE INSERT (actor, username, action) ON public.oneledger_account_audit FROM oneledger_api;
REVOKE USAGE ON SEQUENCE public.oneledger_account_audit_audit_id_seq,
    public.oneledger_recovery_requests_request_id_seq FROM oneledger_api;
REVOKE SELECT ON public.subsidiaries, public.corporate_accounts, public.tier_account_mappings FROM oneledger_api;
REVOKE USAGE ON SCHEMA public FROM oneledger_api;
DROP ROLE oneledger_api;

DO $rollback$
DECLARE
    tables text[] := ARRAY[
        'access_audit', 'account_audit', 'corporate_accounts', 'entity_access',
        'erp_modernization', 'erp_modernization_audit', 'import_audit', 'import_batches',
        'import_lines', 'journal_audit', 'journal_batches', 'journal_lines',
        'ledger_links', 'oneledger_account_audit', 'oneledger_recovery_requests',
        'oneledger_reset_tokens', 'period_locks', 'recovery_requests', 'subsidiaries',
        'subsidiary_audit', 'tier_account_mappings', 'transactions', 'users'
    ];
    sequences text[] := ARRAY[
        'access_audit_audit_id_seq', 'account_audit_audit_id_seq', 'erp_modernization_audit_audit_id_seq',
        'import_audit_audit_id_seq', 'import_batches_batch_id_seq', 'import_lines_line_id_seq',
        'journal_audit_event_id_seq', 'journal_batches_batch_id_seq', 'journal_lines_line_id_seq',
        'oneledger_account_audit_audit_id_seq', 'oneledger_recovery_requests_request_id_seq',
        'recovery_requests_request_id_seq', 'subsidiary_audit_audit_id_seq', 'transactions_record_id_seq'
    ];
    object_name text;
BEGIN
    FOREACH object_name IN ARRAY tables LOOP
        EXECUTE format('ALTER TABLE public.%I DISABLE ROW LEVEL SECURITY', object_name);
        EXECUTE format('GRANT ALL PRIVILEGES ON TABLE public.%I TO anon, authenticated, service_role', object_name);
    END LOOP;
    FOREACH object_name IN ARRAY sequences LOOP
        EXECUTE format('GRANT ALL PRIVILEGES ON SEQUENCE public.%I TO anon, authenticated, service_role', object_name);
    END LOOP;
END
$rollback$;

GRANT USAGE ON SCHEMA public TO PUBLIC, anon, authenticated, service_role;
ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public
    GRANT ALL PRIVILEGES ON TABLES TO anon, authenticated;
ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public
    GRANT INSERT, UPDATE, DELETE, TRUNCATE, REFERENCES, TRIGGER, MAINTAIN ON TABLES TO service_role;
ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public
    GRANT ALL PRIVILEGES ON SEQUENCES TO anon, authenticated, service_role;
ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public
    GRANT EXECUTE ON FUNCTIONS TO anon, authenticated, service_role;

COMMIT;
