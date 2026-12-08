-- Operational rollback, not reactivation of the vulnerable function.
-- Disable workflow and ledger reporting, drain traffic. Keep data/audit intact.
BEGIN;
REVOKE EXECUTE ON FUNCTION oneledger_draft_private.workflow(text,text,uuid,integer,text,text,text),
 oneledger_draft_private.review_queue(text,text) FROM oneledger_api;
COMMIT;
