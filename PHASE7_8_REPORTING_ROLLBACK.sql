-- Operational rollback: disable report flag; retain all accounting data.
BEGIN;
REVOKE EXECUTE ON FUNCTION oneledger_draft_private.ledger_report(text,text,text,text,integer,integer) FROM oneledger_api;
COMMIT;
