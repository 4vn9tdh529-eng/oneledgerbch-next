-- Operational rollback: disable workflow flags and drain requests before revoking grants. Preserve records.
BEGIN;
REVOKE EXECUTE ON FUNCTION oneledger_draft_private.workflow(text,text,uuid,integer,text,text,text),
 oneledger_draft_private.review_queue(text,text) FROM oneledger_api;
COMMIT;
