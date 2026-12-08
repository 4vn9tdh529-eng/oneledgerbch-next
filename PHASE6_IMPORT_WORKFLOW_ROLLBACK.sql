-- Disable both import feature flags first; preserve every source and financial record.
BEGIN;
REVOKE EXECUTE ON FUNCTION oneledger_import_private.stage(text,text,text,text,bytea,jsonb),oneledger_import_private.read_batches(text,text,integer,integer),oneledger_import_private.act(text,text,integer,integer,text,text,integer),oneledger_import_private.review_count(text),oneledger_import_private.source_batch(text,text,integer,integer),oneledger_import_private.create_reversal(text,text,integer,text,uuid,text) FROM oneledger_api;
REVOKE USAGE ON SCHEMA oneledger_import_private FROM oneledger_api;
COMMIT;
