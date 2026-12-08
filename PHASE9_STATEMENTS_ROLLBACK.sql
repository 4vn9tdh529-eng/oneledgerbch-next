-- Return app to prior code before revoking access. No ledger or historical data changes.
BEGIN;
REVOKE EXECUTE ON FUNCTION oneledger_draft_private.financial_data(text,text,text),oneledger_draft_private.financial_detail(text,text,text,text,text,text,text,integer,integer) FROM oneledger_api;
COMMIT;
