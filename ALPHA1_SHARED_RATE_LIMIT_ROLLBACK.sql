-- Take hosted authentication offline before rollback. Vercel fails closed
-- when shared throttling is unavailable. Retain bucket state for review.
BEGIN;
SET LOCAL lock_timeout = '5s';
REVOKE EXECUTE ON FUNCTION oneledger_rate_private.check_and_record(text, text) FROM oneledger_api;
REVOKE USAGE ON SCHEMA oneledger_rate_private FROM oneledger_api;
COMMIT;
