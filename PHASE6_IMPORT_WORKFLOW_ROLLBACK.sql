-- Operational rollback. Disable import flags before revocation; preserve all data.
BEGIN;
REVOKE EXECUTE ON FUNCTION oneledger_import_private.stage(text,text,text,text,bytea,jsonb),oneledger_import_private.read_batches(text,text,integer),oneledger_import_private.act(text,text,integer,integer,text,text) FROM oneledger_api;
REVOKE USAGE ON SCHEMA oneledger_import_private FROM oneledger_api;
COMMIT;
