-- Operational rollback: disable workflow and persistent drafts; drain traffic first.
-- Retain all return metadata, comments and accounting records.
BEGIN;
REVOKE EXECUTE ON FUNCTION oneledger_draft_private.read_drafts(text,text,uuid),
 oneledger_draft_private.save_draft(text,text,uuid,integer,text,text,jsonb),
 oneledger_draft_private.discard_draft(text,text,uuid,integer),
 oneledger_draft_private.workflow(text,text,uuid,integer,text,text,text),
 oneledger_draft_private.review_queue(text,text),oneledger_draft_private.review_count(text),
 oneledger_draft_private.create_reversal(text,text,uuid,uuid,text) FROM oneledger_api;
COMMIT;
