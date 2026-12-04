-- Operational rollback after approval. Keep the mapping revisions and audit history.
BEGIN;
SET LOCAL lock_timeout = '5s';

REVOKE EXECUTE ON FUNCTION oneledger_mapping_private.approve_mapping(integer, text, text, bigint, text)
FROM oneledger_mapping_executor;

COMMIT;
