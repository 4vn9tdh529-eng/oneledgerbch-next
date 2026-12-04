-- Read-only inspection using the existing FastAPI login. Run before approval.
BEGIN READ ONLY;
SET LOCAL statement_timeout = '10s';

SELECT current_user, current_setting('server_version') AS server_version,
    to_regnamespace('oneledger_mapping_private') IS NULL AS private_schema_available,
    to_regrole('oneledger_mapping_executor') IS NULL AS executor_role_available,
    has_table_privilege(current_user, 'public.tier_account_mappings', 'SELECT') AS runtime_can_read,
    has_table_privilege(current_user, 'public.tier_account_mappings', 'INSERT,UPDATE,DELETE') AS runtime_can_write;

SELECT c.relname, c.relrowsecurity, c.relforcerowsecurity, pg_get_userbyid(c.relowner) AS owner
FROM pg_class c
WHERE c.oid IN ('public.tier_account_mappings'::regclass, 'public.users'::regclass,
    'public.corporate_accounts'::regclass, to_regclass('public.mapping_review_queue'))
ORDER BY c.relname;

SELECT a.attrelid::regclass::text AS relation, a.attname, format_type(a.atttypid, a.atttypmod) AS type,
    a.attnotnull, pg_get_expr(d.adbin, d.adrelid) AS default_expression
FROM pg_attribute a
LEFT JOIN pg_attrdef d ON d.adrelid = a.attrelid AND d.adnum = a.attnum
WHERE a.attnum > 0 AND NOT a.attisdropped AND (
    a.attrelid IN ('public.tier_account_mappings'::regclass, to_regclass('public.mapping_review_queue'))
    OR a.attrelid = 'public.users'::regclass AND a.attname IN ('username', 'role', 'status')
    OR a.attrelid = 'public.corporate_accounts'::regclass AND a.attname IN ('account_code', 'active')
)
ORDER BY relation, a.attnum;

SELECT conrelid::regclass::text AS relation, pg_get_constraintdef(oid) AS definition
FROM pg_constraint
WHERE conrelid = 'public.tier_account_mappings'::regclass
ORDER BY conname;

SELECT rolname, has_schema_privilege(oid, 'public', 'USAGE') AS public_schema_usage
FROM pg_roles WHERE rolname IN ('anon', 'authenticated', 'service_role');

SELECT tier.number AS tier, count(m.source_code) AS mappings,
    count(*) FILTER (WHERE source_code = '' OR octet_length(source_code) > 128
        OR source_code ~ '[[:cntrl:]]' OR source_code <> btrim(source_code)) AS irregular_source_codes
FROM generate_series(1, 4) AS tier(number)
LEFT JOIN public.tier_account_mappings m ON m.tier = tier.number
GROUP BY tier.number ORDER BY tier.number;

SELECT tgname AS non_internal_mapping_trigger
FROM pg_trigger WHERE tgrelid = 'public.tier_account_mappings'::regclass AND NOT tgisinternal;

SELECT rolname, rolcreaterole FROM pg_roles WHERE rolname = 'postgres';
ROLLBACK;
