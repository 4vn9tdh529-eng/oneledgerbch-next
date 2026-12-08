-- Operational rollback; disable feature and drain traffic; retain accounts and audit rows.
BEGIN;
REVOKE EXECUTE ON FUNCTION oneledger_draft_private.coa_list(text),
 oneledger_draft_private.coa_save(text,text,bigint,text,text,text,boolean,boolean) FROM oneledger_api;
COMMIT;
