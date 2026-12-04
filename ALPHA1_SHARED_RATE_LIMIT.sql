-- Apply as postgres after explicit approval and backup verification.
BEGIN;
SET LOCAL lock_timeout = '5s';

CREATE SCHEMA oneledger_rate_private;
REVOKE ALL ON SCHEMA oneledger_rate_private FROM PUBLIC, anon, authenticated, service_role;

CREATE TABLE oneledger_rate_private.buckets (
    kind text NOT NULL CHECK (kind IN ('ip', 'user')),
    key_hash text NOT NULL CHECK (key_hash ~ '^[0-9a-f]{64}$'),
    attempts timestamptz[] NOT NULL DEFAULT '{}',
    expires_at timestamptz NOT NULL,
    PRIMARY KEY (kind, key_hash)
);
CREATE INDEX rate_buckets_expiry_idx ON oneledger_rate_private.buckets (expires_at);
REVOKE ALL ON TABLE oneledger_rate_private.buckets
    FROM PUBLIC, anon, authenticated, service_role, oneledger_api, oneledger_mapping_executor;

CREATE FUNCTION oneledger_rate_private.check_and_record(ip_hash text, user_hash text)
RETURNS integer
LANGUAGE plpgsql VOLATILE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
SET lock_timeout = '3s'
AS $body$
DECLARE
    ip_attempts timestamptz[];
    user_attempts timestamptz[];
    now_at timestamptz;
BEGIN
    IF ip_hash IS NULL OR ip_hash !~ '^[0-9a-f]{64}$'
       OR (user_hash IS NOT NULL AND user_hash !~ '^[0-9a-f]{64}$') THEN
        RAISE EXCEPTION 'Invalid rate-limit keys' USING ERRCODE = '22023';
    END IF;

    -- Every caller takes the IP lock first. UPSERT locks or creates the row
    -- atomically even if another transaction has just pruned an expired row.
    INSERT INTO oneledger_rate_private.buckets (kind, key_hash, expires_at)
    VALUES ('ip', ip_hash, clock_timestamp() + interval '5 minutes')
    ON CONFLICT (kind, key_hash) DO UPDATE SET key_hash = EXCLUDED.key_hash
    RETURNING attempts INTO ip_attempts;

    now_at := clock_timestamp();
    ip_attempts := ARRAY(SELECT t FROM unnest(ip_attempts) t WHERE t > now_at - interval '5 minutes' ORDER BY t);
    IF cardinality(ip_attempts) >= 40 THEN
        RETURN GREATEST(1, CEIL(EXTRACT(EPOCH FROM ip_attempts[1] + interval '5 minutes' - now_at))::integer);
    END IF;

    IF user_hash IS NOT NULL THEN
        INSERT INTO oneledger_rate_private.buckets (kind, key_hash, expires_at)
        VALUES ('user', user_hash, clock_timestamp() + interval '5 minutes')
        ON CONFLICT (kind, key_hash) DO UPDATE SET key_hash = EXCLUDED.key_hash
        RETURNING attempts INTO user_attempts;

        now_at := clock_timestamp();
        user_attempts := ARRAY(SELECT t FROM unnest(user_attempts) t WHERE t > now_at - interval '5 minutes' ORDER BY t);
        IF cardinality(user_attempts) >= 8 THEN
            -- Rejected attempts from new IPs should not create durable empty buckets.
            IF cardinality(ip_attempts) = 0 THEN
                DELETE FROM oneledger_rate_private.buckets WHERE kind = 'ip' AND key_hash = ip_hash;
            END IF;
            RETURN GREATEST(1, CEIL(EXTRACT(EPOCH FROM user_attempts[1] + interval '5 minutes' - now_at))::integer);
        END IF;
        UPDATE oneledger_rate_private.buckets
        SET attempts = array_append(user_attempts, now_at), expires_at = now_at + interval '5 minutes'
        WHERE kind = 'user' AND key_hash = user_hash;
    END IF;

    UPDATE oneledger_rate_private.buckets
    SET attempts = array_append(ip_attempts, now_at), expires_at = now_at + interval '5 minutes'
    WHERE kind = 'ip' AND key_hash = ip_hash;

    -- Trim a bounded batch without waiting for other request locks.
    WITH expired AS (
        SELECT kind, key_hash FROM oneledger_rate_private.buckets
        WHERE expires_at <= now_at
        ORDER BY expires_at
        LIMIT 64 FOR UPDATE SKIP LOCKED
    )
    DELETE FROM oneledger_rate_private.buckets b USING expired e
    WHERE b.kind = e.kind AND b.key_hash = e.key_hash;
    RETURN 0;
END;
$body$;

REVOKE ALL ON FUNCTION oneledger_rate_private.check_and_record(text, text)
    FROM PUBLIC, anon, authenticated, service_role, oneledger_mapping_executor;
GRANT USAGE ON SCHEMA oneledger_rate_private TO oneledger_api;
GRANT EXECUTE ON FUNCTION oneledger_rate_private.check_and_record(text, text) TO oneledger_api;

COMMIT;
