-- Post-migration verification for an isolated database or an approved rollout.
-- Run as an operator able to assume the three gateway roles. No records are read.
BEGIN READ ONLY;

DO $inventory$
DECLARE
    gateway_role text;
BEGIN
    IF (SELECT count(*) FROM pg_class
        WHERE relnamespace = 'public'::regnamespace AND relkind = 'r' AND relrowsecurity) <> 23 THEN
        RAISE EXCEPTION 'Expected RLS on all 23 audited OneLedger tables';
    END IF;
    FOREACH gateway_role IN ARRAY ARRAY['anon', 'authenticated', 'service_role'] LOOP
        IF has_schema_privilege(gateway_role, 'public', 'USAGE') OR EXISTS (
            SELECT 1 FROM pg_class c
            WHERE c.relnamespace = 'public'::regnamespace AND (
                (c.relkind = 'r' AND (
                    has_table_privilege(gateway_role, c.oid, 'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER,MAINTAIN')
                    OR has_any_column_privilege(gateway_role, c.oid, 'SELECT,INSERT,UPDATE,REFERENCES')))
                OR (c.relkind = 'S' AND has_sequence_privilege(gateway_role, c.oid, 'USAGE,SELECT,UPDATE'))
            )
        ) THEN
            RAISE EXCEPTION '% retains gateway privileges in public', gateway_role;
        END IF;
    END LOOP;
    IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'oneledger_api'
               AND (rolcanlogin OR rolsuper OR rolbypassrls OR rolcreaterole OR rolcreatedb OR rolreplication))
       OR EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'authenticator'
                  AND pg_has_role(oid, 'oneledger_api', 'MEMBER'))
       OR pg_has_role('anon', 'oneledger_api', 'MEMBER')
       OR pg_has_role('authenticated', 'oneledger_api', 'MEMBER')
       OR pg_has_role('service_role', 'oneledger_api', 'MEMBER') THEN
        RAISE EXCEPTION 'Gateway roles can assume FastAPI privileges or the runtime group is elevated';
    END IF;
    IF NOT has_column_privilege('oneledger_api', 'public.users', 'password_hash', 'SELECT')
       OR NOT has_table_privilege('oneledger_api', 'public.subsidiaries', 'SELECT')
       OR NOT has_table_privilege('oneledger_api', 'public.corporate_accounts', 'SELECT')
       OR NOT has_table_privilege('oneledger_api', 'public.tier_account_mappings', 'SELECT')
       OR has_table_privilege('oneledger_api', 'public.users', 'DELETE')
       OR has_table_privilege('oneledger_api', 'public.transactions', 'SELECT,INSERT,UPDATE,DELETE')
       OR has_table_privilege('oneledger_api', 'public.tier_account_mappings', 'INSERT,UPDATE,DELETE') THEN
        RAISE EXCEPTION 'Unexpected FastAPI database capabilities';
    END IF;
END
$inventory$;

DO $gateway_probes$
DECLARE
    gateway_role text;
    table_name text;
BEGIN
    FOREACH gateway_role IN ARRAY ARRAY['anon','authenticated','service_role'] LOOP
        EXECUTE format('SET LOCAL ROLE %I', gateway_role);
        FOREACH table_name IN ARRAY ARRAY['users','entity_access','subsidiaries','journal_lines','transactions','tier_account_mappings','oneledger_reset_tokens'] LOOP
            BEGIN
                EXECUTE format('SELECT 1 FROM public.%I LIMIT 0', table_name);
                RAISE EXCEPTION '% unexpectedly authorized for %', gateway_role, table_name;
            EXCEPTION WHEN insufficient_privilege THEN
                NULL;
            END;
        END LOOP;
        RESET ROLE;
    END LOOP;
END
$gateway_probes$;

ROLLBACK;
