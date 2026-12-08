-- Operational rollback only; requires approval. Preserve all saved drafts and audits.
-- Disable Alpha 2 draft routes / drain traffic before revoking privileges.
BEGIN;
REVOKE EXECUTE ON FUNCTION oneledger_draft_private.read_drafts(text,text,uuid),
 oneledger_draft_private.save_draft(text,text,uuid,integer,text,text,jsonb),
 oneledger_draft_private.discard_draft(text,text,uuid,integer) FROM oneledger_api;
REVOKE USAGE ON SCHEMA oneledger_draft_private FROM oneledger_api;
COMMIT;
