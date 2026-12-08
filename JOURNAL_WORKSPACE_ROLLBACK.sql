-- Revoke newly introduced entrypoints only after returning application to verified pre-workspace version.
-- Keep corrected snapshots and audit history; do not restore an earlier stage function that can overwrite corrections.
BEGIN;
REVOKE EXECUTE ON FUNCTION oneledger_draft_private.search_journals(text,text,integer,text,text,text,text,boolean,integer,integer),oneledger_draft_private.journal_lookup(text,text,text,integer),oneledger_import_private.correct_group(text,text,integer,integer,integer,jsonb,text),oneledger_import_private.read_batches(text,text,integer,integer,integer,boolean) FROM oneledger_api;
COMMIT;
