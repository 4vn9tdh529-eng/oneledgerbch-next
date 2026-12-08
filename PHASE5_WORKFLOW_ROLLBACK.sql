-- Operational rollback: drain traffic, disable feature flags, retain records and workflow states.
BEGIN;
REVOKE EXECUTE ON FUNCTION oneledger_draft_private.create_reversal(text,text,uuid,uuid,text), oneledger_draft_private.workflow(text,text,uuid,integer,text,text,text),
 oneledger_draft_private.review_queue(text,text) FROM oneledger_api;
COMMIT;
