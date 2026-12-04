-- Review draft. This file is outside the deployment and migration workflow.
-- Live execution requires explicit approval and a verified pre-migration backup.
-- Provision a separate login for the backend mapping writer after approval.
-- Grant that login oneledger_mapping_executor and keep its credentials server-side.

BEGIN;
SET LOCAL lock_timeout = '5s';

-- Preserve the completed Phase 3 gateway restrictions and use the audited table owner.
DO $preflight$
BEGIN
    IF current_user <> 'postgres' OR EXISTS (
        SELECT 1 FROM pg_class
        WHERE oid IN ('public.users'::regclass, 'public.corporate_accounts'::regclass,
                      'public.tier_account_mappings'::regclass)
          AND (relowner <> current_user::regrole OR NOT relrowsecurity OR relforcerowsecurity)
    ) THEN
        RAISE EXCEPTION 'Expected the audited postgres table owner and Phase 3 RLS';
    END IF;
    IF has_schema_privilege('anon', 'public', 'USAGE')
       OR has_schema_privilege('authenticated', 'public', 'USAGE')
       OR has_schema_privilege('service_role', 'public', 'USAGE') THEN
        RAISE EXCEPTION 'The Phase 3 gateway restrictions are missing';
    END IF;
END
$preflight$;

CREATE ROLE oneledger_mapping_executor NOLOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION NOBYPASSRLS;
CREATE SCHEMA oneledger_mapping_private;
REVOKE ALL ON SCHEMA oneledger_mapping_private FROM PUBLIC, anon, authenticated, service_role;

-- Approval is explicit. Existing records remain at revision zero pending review.
ALTER TABLE public.tier_account_mappings
    ADD COLUMN revision bigint NOT NULL DEFAULT 0,
    ADD COLUMN approved_by text,
    ADD COLUMN approved_at timestamptz,
    ADD CONSTRAINT tier_account_mappings_approval_state CHECK (
        (revision = 0 AND approved_by IS NULL AND approved_at IS NULL)
        OR (revision > 0 AND approved_by IS NOT NULL AND approved_at IS NOT NULL)
    );

CREATE TABLE oneledger_mapping_private.mapping_audit (
    tier integer NOT NULL,
    source_code text NOT NULL,
    revision bigint NOT NULL,
    action text NOT NULL,
    actor text NOT NULL,
    occurred_at timestamptz NOT NULL,
    before_state jsonb,
    after_state jsonb NOT NULL,
    PRIMARY KEY (tier, source_code, revision),
    FOREIGN KEY (tier, source_code)
        REFERENCES public.tier_account_mappings (tier, source_code) ON DELETE RESTRICT,
    CHECK (
        (action = 'create' AND revision = 1 AND before_state IS NULL)
        OR (action = 'approve_legacy' AND revision = 1 AND before_state IS NOT NULL)
        OR (action = 'replace' AND revision > 1 AND before_state IS NOT NULL)
    )
);

REVOKE ALL ON TABLE oneledger_mapping_private.mapping_audit FROM PUBLIC, anon, authenticated, service_role;

CREATE FUNCTION oneledger_mapping_private.approve_mapping(
    p_tier integer,
    p_source_code text,
    p_corporate_code text,
    p_expected_revision bigint,
    p_actor text
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    old_row public.tier_account_mappings%ROWTYPE;
    new_row public.tier_account_mappings%ROWTYPE;
    change_action text;
    changed_at_utc timestamptz;
    legacy_timestamp text;
BEGIN
    -- The API takes the actor from the validated session, never the JSON body.
    -- The row lock keeps role and account status stable until this write commits.
    PERFORM 1 FROM public.users
    WHERE username = p_actor AND role = 'admin' AND status = 'approved'
    FOR SHARE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Administrator required' USING ERRCODE = '42501';
    END IF;

    IF p_tier IS NULL OR p_tier NOT BETWEEN 1 AND 4
       OR p_source_code IS NULL OR p_source_code = ''
       OR octet_length(p_source_code) > 128
       OR p_source_code ~ '[[:cntrl:]]'
       OR p_source_code IS DISTINCT FROM btrim(p_source_code)
       OR (p_expected_revision IS NOT NULL AND p_expected_revision < 0)
    THEN
        RAISE EXCEPTION 'Invalid tier, source code, or revision' USING ERRCODE = '22023';
    END IF;

    PERFORM 1 FROM public.corporate_accounts
    WHERE account_code = p_corporate_code AND active = 1
    FOR SHARE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Destination account must exist and be active' USING ERRCODE = '22023';
    END IF;

    SELECT * INTO old_row FROM public.tier_account_mappings
    WHERE tier = p_tier AND source_code = p_source_code FOR UPDATE;

    IF FOUND THEN
        IF old_row.revision IS DISTINCT FROM p_expected_revision THEN
            RAISE EXCEPTION 'Mapping changed. Reload before approving.' USING ERRCODE = 'OL409';
        END IF;
        IF old_row.revision > 0 AND old_row.corporate_code = p_corporate_code THEN
            RAISE EXCEPTION 'This destination is already approved' USING ERRCODE = 'OL409';
        END IF;
        change_action := CASE WHEN old_row.revision = 0 THEN 'approve_legacy' ELSE 'replace' END;
    ELSE
        IF p_expected_revision IS NOT NULL THEN
            RAISE EXCEPTION 'Mapping changed. Reload before approving.' USING ERRCODE = 'OL409';
        END IF;
        change_action := 'create';
    END IF;

    changed_at_utc := clock_timestamp();
    legacy_timestamp := to_char(changed_at_utc AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.US"Z"');

    IF change_action = 'create' THEN
        INSERT INTO public.tier_account_mappings (
            tier, source_code, corporate_code, changed_by, changed_at, revision, approved_by, approved_at
        ) VALUES (
            p_tier, p_source_code, p_corporate_code, p_actor, legacy_timestamp, 1, p_actor, changed_at_utc
        )
        ON CONFLICT (tier, source_code) DO NOTHING
        RETURNING * INTO new_row;
        IF NOT FOUND THEN
            RAISE EXCEPTION 'Mapping already exists. Reload before approving.' USING ERRCODE = 'OL409';
        END IF;
    ELSE
        UPDATE public.tier_account_mappings
        SET corporate_code = p_corporate_code, changed_by = p_actor, changed_at = legacy_timestamp,
            revision = old_row.revision + 1, approved_by = p_actor, approved_at = changed_at_utc
        WHERE tier = p_tier AND source_code = p_source_code
        RETURNING * INTO new_row;
    END IF;

    INSERT INTO oneledger_mapping_private.mapping_audit (
        tier, source_code, revision, action, actor, occurred_at, before_state, after_state
    ) VALUES (
        p_tier, p_source_code, new_row.revision, change_action, p_actor, changed_at_utc,
        CASE WHEN change_action = 'create' THEN NULL ELSE to_jsonb(old_row) END,
        to_jsonb(new_row)
    );

    RETURN to_jsonb(new_row);
END;
$function$;

REVOKE ALL ON FUNCTION oneledger_mapping_private.approve_mapping(integer, text, text, bigint, text)
FROM PUBLIC, anon, authenticated, service_role;
GRANT USAGE ON SCHEMA oneledger_mapping_private TO oneledger_mapping_executor;
GRANT EXECUTE ON FUNCTION oneledger_mapping_private.approve_mapping(integer, text, text, bigint, text)
TO oneledger_mapping_executor;
GRANT SELECT ON TABLE oneledger_mapping_private.mapping_audit TO oneledger_mapping_executor;

COMMIT;
