-- Disable ONELEDGER_INTERCOMPANY_RECONCILIATION and drain requests before revoking.
BEGIN;
REVOKE EXECUTE ON FUNCTION oneledger_draft_private.intercompany_reconciliation(text,text,text,integer,integer) FROM oneledger_api;
COMMIT;
