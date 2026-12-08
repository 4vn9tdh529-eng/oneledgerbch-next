-- Operational rollback: disable workflow flags and drain traffic before revoking execution.
-- Retain comments and all previous audit/ledger data.
BEGIN;
REVOKE EXECUTE ON FUNCTION oneledger_draft_private.workflow(text,text,uuid,integer,text,text,text),
 oneledger_draft_private.review_queue(text,text) FROM oneledger_api;
COMMIT;
