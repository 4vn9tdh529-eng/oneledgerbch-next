-- Operational rollback: disable persistent drafts/workflow and drain traffic first. Preserve all records.
BEGIN;
REVOKE EXECUTE ON FUNCTION oneledger_draft_private.partner_catalog(text,text),oneledger_draft_private.partner_alias_add(text,text,text,text),
 oneledger_draft_private.save_draft_partner(text,text,uuid,integer,text,text,jsonb,boolean,text),
 oneledger_draft_private.read_drafts(text,text,uuid),oneledger_draft_private.save_draft(text,text,uuid,integer,text,text,jsonb),
 oneledger_draft_private.discard_draft(text,text,uuid,integer),oneledger_draft_private.workflow(text,text,uuid,integer,text,text,text),
 oneledger_draft_private.review_queue(text,text),oneledger_draft_private.review_count(text),oneledger_draft_private.create_reversal(text,text,uuid,uuid,text) FROM oneledger_api;
COMMIT;
