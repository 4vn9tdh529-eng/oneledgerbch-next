-- Disable ONELEDGER_ELIMINATIONS, drain requests; preserve journals and approvals.
BEGIN;
REVOKE EXECUTE ON FUNCTION oneledger_draft_private.adjustment_reconciliation(text,text,text,integer,integer),oneledger_draft_private.elimination_submit(text,uuid,text,text,text,text,jsonb),oneledger_draft_private.elimination_decide(text,uuid,text,text),oneledger_draft_private.elimination_workspace(text,text,integer,integer,uuid),oneledger_draft_private.adjusted_financial_data(text,text,text),oneledger_draft_private.adjusted_financial_detail(text,text,text,text,text,text,text,integer,integer) FROM oneledger_api;
COMMIT;
