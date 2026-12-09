-- Disable ONELEDGER_COMBINED_REPORTING and drain requests first.
BEGIN;
REVOKE EXECUTE ON FUNCTION oneledger_draft_private.combined_financial_data(text,text,text),oneledger_draft_private.combined_financial_detail(text,text,text,text,text,text,text,integer,integer) FROM oneledger_api;
COMMIT;
