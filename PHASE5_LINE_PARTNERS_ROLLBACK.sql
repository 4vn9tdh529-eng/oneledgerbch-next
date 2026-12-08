-- Disable workflow before revoking access; preserve all financial data.
BEGIN;
REVOKE EXECUTE ON FUNCTION oneledger_draft_private.save_draft_rows(text,text,uuid,integer,text,text,jsonb,boolean),oneledger_draft_private.workflow(text,text,uuid,integer,text,text,text),oneledger_draft_private.review_queue(text,text),oneledger_draft_private.create_reversal(text,text,uuid,uuid,text) FROM oneledger_api;
COMMIT;
