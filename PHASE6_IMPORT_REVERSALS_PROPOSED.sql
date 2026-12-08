-- PROPOSED after revised PHASE6_IMPORT_WORKFLOW_PROPOSED.sql. Isolated DB only.
BEGIN;
DO $$ BEGIN IF current_user<>'postgres' THEN RAISE EXCEPTION 'Reviewed postgres owner required'; END IF; END $$;
ALTER TABLE oneledger_draft_private.drafts ADD COLUMN reverses_import_batch integer REFERENCES public.import_batches(batch_id),
 ADD COLUMN reverses_import_tx text,
 ADD CONSTRAINT import_reversal_source CHECK((reverses_import_batch IS NULL AND reverses_import_tx IS NULL)
 OR (reverses_import_batch IS NOT NULL AND reverses_import_tx IS NOT NULL AND reverses_batch_id IS NULL));
CREATE OR REPLACE FUNCTION oneledger_draft_private.validated_snapshot(p_key uuid,p_counterparty text)
RETURNS jsonb LANGUAGE plpgsql SET search_path=pg_catalog AS $$
DECLARE d oneledger_draft_private.drafts%ROWTYPE; b public.journal_batches%ROWTYPE;
 l public.journal_lines%ROWTYPE; saved jsonb; old_line jsonb;
 result jsonb:='[]'::jsonb; original_rows jsonb; original_line jsonb; required_cp text; reversed_record integer; pos integer:=0; dr numeric:=0; cr numeric:=0;
 vd numeric; vc numeric; mr bigint; dest text; requires_ic boolean:=false; row_ic boolean; row_cp text; tagged_count integer:=0;
BEGIN
 SELECT * INTO STRICT d FROM oneledger_draft_private.drafts WHERE draft_key=p_key;
 SELECT * INTO STRICT b FROM public.journal_batches WHERE batch_id=d.batch_id;
 IF b.posting_month !~ '^[0-9]{4}-(0[1-9]|1[0-2])$' OR left(b.posting_month,4)='0000' THEN
  RAISE EXCEPTION 'Invalid posting month' USING ERRCODE='22023';
 END IF;
 -- Prevent a concurrent lock insert even when this period has no lock row.
 LOCK TABLE public.period_locks IN SHARE MODE;
 IF EXISTS(SELECT 1 FROM public.period_locks WHERE posting_month=b.posting_month) THEN
  RAISE EXCEPTION 'Posting period locked' USING ERRCODE='OL423';
 END IF;
 IF d.reverses_batch_id IS NOT NULL THEN
  SELECT original.counterparty INTO required_cp FROM oneledger_draft_private.drafts original
   JOIN public.journal_batches ob ON ob.batch_id=original.batch_id
   WHERE original.batch_id=d.reverses_batch_id AND ob.status='posted' AND ob.deleted_at IS NULL
   AND original.entity_id=d.entity_id;
  IF NOT FOUND OR required_cp IS DISTINCT FROM p_counterparty THEN
   RAISE EXCEPTION 'Reversal must use original counterparty' USING ERRCODE='22023';
  END IF;
  SELECT jsonb_agg(jsonb_build_object('record_id',t.record_id,'account',t.account_code,
    'debit',t.debit_amount,'credit',t.credit_amount,'counterparty',t.phase5_counterparty,'intercompany',t.intercompany_flag) ORDER BY t.record_id)
   INTO original_rows FROM public.transactions t WHERE t.batch_origin='journal' AND t.batch_number=d.reverses_batch_id
   AND t.subsidiary_id=d.entity_id;
  IF original_rows IS NULL THEN RAISE EXCEPTION 'Original ledger missing' USING ERRCODE='22023'; END IF;
 END IF;
 IF d.reverses_import_batch IS NOT NULL THEN
  SELECT jsonb_agg(jsonb_build_object('record_id',t.record_id,'account',t.account_code,
   'debit',t.debit_amount,'credit',t.credit_amount,'counterparty',t.phase5_counterparty,'intercompany',t.intercompany_flag,'source',t.source_account_code,'mapping_revision',t.phase5_mapping_revision) ORDER BY t.record_id),
   min(t.phase5_counterparty) INTO original_rows,required_cp
  FROM public.transactions t WHERE t.batch_origin='import' AND t.batch_number=d.reverses_import_batch
   AND t.transaction_id=d.reverses_import_tx AND t.subsidiary_id=d.entity_id;
  IF original_rows IS NULL OR required_cp IS DISTINCT FROM p_counterparty OR NOT d.line_partner_mode THEN
   RAISE EXCEPTION 'Reversal must use original counterparty' USING ERRCODE='22023'; END IF;
 END IF;
 IF p_counterparty IS NOT NULL THEN
  IF p_counterparty=d.entity_id OR p_counterparty !~ '^(992580|5090(0[1-9]|[1-4][0-9]|50))$' THEN
   RAISE EXCEPTION 'Invalid counterparty' USING ERRCODE='22023';
  END IF;
  PERFORM 1 FROM public.subsidiaries WHERE subsidiary_id=p_counterparty FOR SHARE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Invalid counterparty' USING ERRCODE='22023'; END IF;
 END IF;
 SELECT e.snapshot INTO saved FROM oneledger_draft_private.events e
  WHERE e.draft_key=p_key AND e.action IN ('created','saved') ORDER BY e.revision DESC LIMIT 1;
 IF saved IS NULL OR saved->>'posting_month' IS DISTINCT FROM b.posting_month
  OR saved->>'description' IS DISTINCT FROM b.description THEN
  RAISE EXCEPTION 'Save current draft first' USING ERRCODE='OL409';
 END IF;
 IF d.line_partner_mode AND (jsonb_typeof(saved->'line_partners') IS DISTINCT FROM 'array' OR jsonb_array_length(saved->'line_partners')<>jsonb_array_length(saved->'lines')) THEN
  RAISE EXCEPTION 'Save current row partner selections first' USING ERRCODE='OL409';
 END IF;
 FOR l IN SELECT * FROM public.journal_lines WHERE batch_id=d.batch_id ORDER BY line_id LOOP
  old_line:=saved->'lines'->pos; pos:=pos+1;
  IF old_line IS NULL OR l.subsidiary_id<>d.entity_id OR l.account_code=''
   OR l.debit_amount !~ '^(|(?:0|[1-9][0-9]{0,11})([.][0-9]{1,2})?)$'
   OR l.credit_amount !~ '^(|(?:0|[1-9][0-9]{0,11})([.][0-9]{1,2})?)$'
   OR l.transaction_date !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$'
   OR left(l.transaction_date,7)<>b.posting_month
   OR to_char(l.transaction_date::date,'YYYY-MM-DD')<>l.transaction_date
   OR old_line->>'debit' IS DISTINCT FROM l.debit_amount OR old_line->>'credit' IS DISTINCT FROM l.credit_amount
   OR old_line->>'date' IS DISTINCT FROM l.transaction_date OR old_line->>'notes' IS DISTINCT FROM l.notes
   OR old_line->>'corporate_code' IS DISTINCT FROM l.account_code THEN
   RAISE EXCEPTION 'Invalid or changed journal line' USING ERRCODE='22023';
  END IF;
  vd:=COALESCE(NULLIF(l.debit_amount,''),'0')::numeric;
  vc:=COALESCE(NULLIF(l.credit_amount,''),'0')::numeric;
  IF (vd>0)=(vc>0) THEN RAISE EXCEPTION 'Exactly one positive amount required' USING ERRCODE='22023'; END IF;
  mr:=NULL;
  IF d.account_mode='local' THEN
   SELECT m.corporate_code,m.revision INTO dest,mr
    FROM public.tier_account_mappings m JOIN public.corporate_accounts a ON a.account_code=m.corporate_code
    WHERE m.tier=d.erp_tier AND m.source_code=l.source_account_code AND m.revision>0
      AND m.approved_by IS NOT NULL AND m.approved_at IS NOT NULL AND a.active=1 FOR SHARE OF m,a;
   IF NOT FOUND OR dest IS DISTINCT FROM l.account_code OR mr IS DISTINCT FROM (old_line->>'mapping_revision')::bigint
     OR old_line->>'account' IS DISTINCT FROM l.source_account_code THEN
    RAISE EXCEPTION 'Mapping changed; reopen and resave draft' USING ERRCODE='OL409';
   END IF;
  ELSE
   PERFORM 1 FROM public.corporate_accounts a WHERE a.account_code=l.account_code AND a.active=1 FOR SHARE;
   IF NOT FOUND OR l.source_account_code IS NOT NULL OR old_line->>'account' IS DISTINCT FROM l.account_code THEN
    RAISE EXCEPTION 'Account unavailable' USING ERRCODE='22023';
   END IF;
  END IF;
  reversed_record:=NULL;
  IF d.reverses_batch_id IS NOT NULL OR d.reverses_import_batch IS NOT NULL THEN
   original_line:=original_rows->(pos-1);
   IF original_line IS NULL OR l.account_code IS DISTINCT FROM original_line->>'account'
    OR vd IS DISTINCT FROM (original_line->>'credit')::numeric
    OR vc IS DISTINCT FROM (original_line->>'debit')::numeric THEN
    RAISE EXCEPTION 'Reversal must exactly offset original lines' USING ERRCODE='22023';
   END IF;
   reversed_record:=(original_line->>'record_id')::integer;
  END IF;
  row_ic:=COALESCE((SELECT a.phase5_intercompany FROM public.corporate_accounts a WHERE a.account_code=l.account_code),false);
  requires_ic:=requires_ic OR row_ic;
  row_cp:=p_counterparty;
  IF d.line_partner_mode THEN
   row_cp:=l.phase5_line_partner;
   IF row_cp IS DISTINCT FROM saved->'line_partners'->>(pos-1) THEN
    RAISE EXCEPTION 'Saved line partner changed' USING ERRCODE='OL409';
   END IF;
   IF row_cp IS NOT NULL AND row_cp IS DISTINCT FROM p_counterparty THEN
    RAISE EXCEPTION 'Intercompany counterparty required' USING ERRCODE='OL422';
   END IF;
   IF row_ic AND row_cp IS NULL THEN
    IF d.saved_partner IS NULL AND p_counterparty IS NOT NULL THEN row_cp:=p_counterparty;
    ELSE RAISE EXCEPTION 'Intercompany counterparty required' USING ERRCODE='OL422'; END IF;
   END IF;
   IF row_cp IS NOT NULL THEN tagged_count:=tagged_count+1; END IF;
   IF (d.reverses_batch_id IS NOT NULL OR d.reverses_import_batch IS NOT NULL) AND (row_cp IS DISTINCT FROM original_line->>'counterparty'
      OR (CASE WHEN row_cp IS NULL THEN 0 ELSE 1 END) IS DISTINCT FROM (original_line->>'intercompany')::integer) THEN
    RAISE EXCEPTION 'Reversal must use original counterparty' USING ERRCODE='22023';
   END IF;
  END IF;
  dr:=dr+vd; cr:=cr+vc;
  result:=result||jsonb_build_array(jsonb_build_object('line_id',l.line_id,'account',l.account_code,
   'source',CASE WHEN d.reverses_import_batch IS NOT NULL THEN original_line->>'source' ELSE l.source_account_code END,'mapping_revision',CASE WHEN d.reverses_import_batch IS NOT NULL THEN (original_line->>'mapping_revision')::bigint ELSE mr END,'reverses_record_id',reversed_record,'debit',vd,'credit',vc,'date',l.transaction_date,'notes',l.notes)||CASE WHEN d.line_partner_mode THEN jsonb_build_object('line_counterparty',row_cp) ELSE '{}'::jsonb END);
 END LOOP;
 IF pos<2 OR pos>1000 OR pos<>jsonb_array_length(saved->'lines') OR dr<>cr OR dr>999999999999.99 THEN
  RAISE EXCEPTION 'Journal must balance and contain at least two valid lines' USING ERRCODE='22023';
 END IF;
 IF (d.reverses_batch_id IS NOT NULL OR d.reverses_import_batch IS NOT NULL) AND pos<>jsonb_array_length(original_rows) THEN
  RAISE EXCEPTION 'Reversal must cover all original lines' USING ERRCODE='22023';
 END IF;
 IF d.line_partner_mode AND p_counterparty IS NOT NULL AND tagged_count=0 THEN
  RAISE EXCEPTION 'Intercompany counterparty required' USING ERRCODE='OL422';
 END IF;
 -- Saved manual designation is a financial control, not only a routing hint.
 IF (requires_ic OR COALESCE(d.saved_intercompany,false) OR d.saved_partner IS NOT NULL) AND p_counterparty IS NULL THEN
  RAISE EXCEPTION 'Intercompany counterparty required' USING ERRCODE='OL422';
 END IF;
 RETURN jsonb_build_object('entity',d.entity_id,'period',b.posting_month,'description',b.description,
  'counterparty',p_counterparty,'reverses_batch_id',d.reverses_batch_id,'total',dr,'lines',result)||CASE WHEN d.reverses_import_batch IS NOT NULL THEN jsonb_build_object('reverses_import_batch',d.reverses_import_batch,'reverses_import_tx',d.reverses_import_tx) ELSE '{}'::jsonb END;
END $$;




CREATE OR REPLACE FUNCTION oneledger_draft_private.create_reversal(p_actor text,p_entity text,p_original uuid,p_new uuid,p_date text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE d oneledger_draft_private.drafts%ROWTYPE; b public.journal_batches%ROWTYPE;
 mode text; tier integer; lines jsonb; result jsonb;
BEGIN
 IF p_original IS NULL OR p_new IS NULL OR p_original=p_new OR p_date IS NULL
  OR p_date !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' OR to_char(p_date::date,'YYYY-MM-DD')<>p_date THEN
  RAISE EXCEPTION 'Invalid reversal request' USING ERRCODE='22023';
 END IF;
 SELECT sc.account_mode,sc.erp_tier INTO mode,tier FROM oneledger_draft_private.scope(p_actor,p_entity,true) sc;
 IF mode<>'corporate' THEN RAISE EXCEPTION 'Corporate reversal permission required' USING ERRCODE='42501'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(p_original::text,509007));
 SELECT * INTO d FROM oneledger_draft_private.drafts WHERE draft_key=p_original AND entity_id=p_entity AND reverses_batch_id IS NULL AND reverses_import_batch IS NULL;
 IF NOT FOUND THEN RAISE EXCEPTION 'Original journal not accessible' USING ERRCODE='42501'; END IF;
 SELECT * INTO b FROM public.journal_batches WHERE batch_id=d.batch_id AND status='posted' AND deleted_at IS NULL FOR SHARE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Original journal not posted' USING ERRCODE='22023'; END IF;
 IF EXISTS(SELECT 1 FROM oneledger_draft_private.drafts rd JOIN public.journal_batches rb ON rb.batch_id=rd.batch_id
  WHERE rd.reverses_batch_id=b.batch_id AND rb.deleted_at IS NULL) THEN
  RAISE EXCEPTION 'An active reversal already exists; refresh the journal list' USING ERRCODE='OL409';
 END IF;
 LOCK TABLE public.period_locks IN SHARE MODE;
 IF EXISTS(SELECT 1 FROM public.period_locks WHERE posting_month=left(p_date,7)) THEN
  RAISE EXCEPTION 'Reversal period is locked' USING ERRCODE='22023';
 END IF;
 SELECT jsonb_agg(jsonb_build_object('account',t.account_code,'debit',round(t.credit_amount,2)::text,
  'credit',round(t.debit_amount,2)::text,'notes','Reversal of journal #'||b.batch_id,'date',p_date)||jsonb_build_object('partner_entity',t.phase5_counterparty) ORDER BY t.record_id)
 INTO lines FROM public.transactions t WHERE t.batch_origin='journal' AND t.batch_number=b.batch_id AND t.subsidiary_id=p_entity;
 IF lines IS NULL OR jsonb_array_length(lines)<2 THEN RAISE EXCEPTION 'Original ledger unavailable' USING ERRCODE='22023'; END IF;
 result:=oneledger_draft_private.save_draft_rows(p_actor,p_entity,p_new,0,left(p_date,7),'Reversal of journal #'||b.batch_id,lines,false);
 UPDATE oneledger_draft_private.drafts SET reverses_batch_id=b.batch_id WHERE draft_key=p_new;
 INSERT INTO public.journal_audit(batch_id,actor,action,at)
  VALUES((result->>'batch_id')::integer,p_actor,'reversal_draft_created',statement_timestamp()::text);
 RETURN result;
END $$;

CREATE OR REPLACE FUNCTION oneledger_draft_private.review_queue(p_actor text,p_entity text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE mode text; tier integer; result jsonb; role_name text;
BEGIN
 SELECT s.account_mode,s.erp_tier INTO mode,tier FROM oneledger_draft_private.scope(p_actor,p_entity,false) s;
 SELECT role INTO role_name FROM public.users WHERE username=p_actor AND status='approved';
 SELECT COALESCE(jsonb_agg(q.item ORDER BY q.batch_id DESC),'[]'::jsonb) INTO result FROM (
  SELECT b.batch_id,jsonb_build_object('draft_key',d.draft_key,'batch_id',b.batch_id,'revision',d.revision,
   'entity',d.entity_id,'description',b.description,'period',b.posting_month,'status',b.status,
   'creator',b.created_by,'counterparty',d.counterparty,'reviewer',d.reviewed_by,
   'review_reason',COALESCE(d.review_reason,CASE WHEN d.counterparty IS NOT NULL THEN 'intercompany' END),
   'can_finalize',mode='corporate' AND role_name IN ('admin','accountant') AND b.status='approved' AND d.reviewed_by=p_actor AND b.created_by<>p_actor,
   'can_reopen',b.created_by=p_actor AND d.requested_from_revision IS NULL AND d.saved_intercompany IS NULL AND d.saved_partner IS NULL AND b.status IN ('pending_review','approved'),
   'returned',d.returned_revision IS NOT NULL,
   'can_identify_partner',mode='corporate' AND role_name IN ('admin','accountant') AND b.status='pending_review' AND d.review_reason='counterparty_required' AND d.counterparty IS NULL AND (NOT d.line_partner_mode OR EXISTS(SELECT 1 FROM public.journal_lines j JOIN public.corporate_accounts a ON a.account_code=j.account_code WHERE j.batch_id=d.batch_id AND a.phase5_intercompany)) AND b.created_by<>p_actor AND d.submitted_by IS DISTINCT FROM p_actor AND b.modified_by<>p_actor,
   'own',b.created_by=p_actor,'reverses_batch_id',d.reverses_batch_id,'reverses_import_batch',d.reverses_import_batch,
   'can_comment',role_name IN ('admin','accountant'),
   'can_reverse',mode='corporate' AND role_name IN ('admin','accountant') AND b.status='posted' AND d.reverses_batch_id IS NULL AND d.reverses_import_batch IS NULL,
   'can_review',mode='corporate' AND role_name IN ('admin','accountant') AND b.created_by<>p_actor AND d.submitted_by IS DISTINCT FROM p_actor AND b.modified_by<>p_actor AND b.status='pending_review',
   'lines',(SELECT COALESCE(jsonb_agg(jsonb_build_object('account',
     CASE WHEN mode='local' THEN l.source_account_code ELSE l.account_code END,
     'debit',l.debit_amount,'credit',l.credit_amount,'date',l.transaction_date,'notes',l.notes,
     'partner_entity',CASE WHEN d.line_partner_mode THEN COALESCE(l.phase5_line_partner,CASE WHEN d.saved_partner IS NULL AND EXISTS(SELECT 1 FROM public.corporate_accounts a WHERE a.account_code=l.account_code AND a.phase5_intercompany) THEN d.counterparty END) ELSE d.counterparty END) ORDER BY l.line_id),'[]'::jsonb)
    FROM public.journal_lines l WHERE l.batch_id=b.batch_id),
   'history',(SELECT COALESCE(jsonb_agg(jsonb_build_object('action',h.action,'actor',h.actor,'at',h.occurred_at,'comment',h.comment)
     ORDER BY h.occurred_at,h.journal_revision,h.event_order,h.comment_id),'[]'::jsonb) FROM (
      SELECT e.action,e.actor,e.occurred_at,e.comment,e.revision AS journal_revision,0 AS event_order,0::bigint AS comment_id
       FROM oneledger_draft_private.workflow_events e WHERE e.draft_key=d.draft_key
      UNION ALL
      SELECT 'comment',c.actor,c.occurred_at,c.comment,c.journal_revision,1,c.comment_id
       FROM oneledger_draft_private.review_comments c WHERE c.draft_key=d.draft_key
     ) h)
   ) AS item
  FROM oneledger_draft_private.drafts d JOIN public.journal_batches b USING(batch_id)
  WHERE d.entity_id=p_entity AND b.deleted_at IS NULL AND
   ((b.created_by=p_actor AND d.account_mode=mode AND d.erp_tier IS NOT DISTINCT FROM tier)
    OR (mode='corporate' AND (b.status='posted' OR (b.status IN ('pending_review','approved','rejected') AND (d.counterparty IS NOT NULL OR d.review_reason IS NOT NULL)))))
  ORDER BY CASE WHEN b.status='pending_review' THEN 0 WHEN b.status='approved' THEN 1 ELSE 2 END,b.batch_id DESC LIMIT 100
 ) q;
 RETURN result;
END $$;



CREATE FUNCTION oneledger_import_private.create_reversal(p_actor text,p_entity text,p_batch integer,p_tx text,p_new uuid,p_date text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE v_mode text; v_lines jsonb; v_result jsonb; v_count integer; v_dr numeric; v_cr numeric; v_partners integer; v_invalid integer;
BEGIN
 SELECT account_mode INTO v_mode FROM oneledger_draft_private.scope(p_actor,p_entity,true);
 IF v_mode<>'corporate' THEN RAISE EXCEPTION 'Corporate reversal permission required' USING ERRCODE='42501'; END IF;
 IF p_new IS NULL OR p_batch IS NULL OR p_tx IS NULL OR length(p_tx) NOT BETWEEN 1 AND 128
 OR p_date IS NULL OR p_date !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' OR to_char(p_date::date,'YYYY-MM-DD')<>p_date THEN
  RAISE EXCEPTION 'Invalid reversal request' USING ERRCODE='22023'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended('import:'||p_entity,509009));
 PERFORM 1 FROM public.import_batches WHERE batch_id=p_batch AND subsidiary_id=p_entity FOR SHARE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Import not accessible' USING ERRCODE='42501'; END IF;
 IF EXISTS(SELECT 1 FROM oneledger_draft_private.drafts d JOIN public.journal_batches b USING(batch_id)
 WHERE d.entity_id=p_entity AND d.reverses_import_batch=p_batch AND d.reverses_import_tx=p_tx AND b.deleted_at IS NULL) THEN
  RAISE EXCEPTION 'An active reversal already exists' USING ERRCODE='OL409'; END IF;
 LOCK TABLE public.period_locks IN SHARE MODE;
 IF EXISTS(SELECT 1 FROM public.period_locks WHERE posting_month=left(p_date,7)) THEN RAISE EXCEPTION 'Period locked' USING ERRCODE='OL423'; END IF;
 SELECT count(*),sum(t.debit_amount),sum(t.credit_amount),count(DISTINCT t.phase5_counterparty),
 count(*) FILTER(WHERE (t.intercompany_flag=1) IS DISTINCT FROM (t.phase5_counterparty IS NOT NULL)
 OR t.debit_amount<>round(t.debit_amount,2) OR t.credit_amount<>round(t.credit_amount,2)
 OR t.debit_amount<0 OR t.credit_amount<0 OR (t.debit_amount>0)=(t.credit_amount>0)
 OR t.debit_amount::text IN ('NaN','Infinity','-Infinity') OR t.credit_amount::text IN ('NaN','Infinity','-Infinity')),
 jsonb_agg(jsonb_build_object('account',t.account_code,'debit',round(t.credit_amount,2)::text,'credit',round(t.debit_amount,2)::text,
 'notes','Reversal of import #'||p_batch||' transaction '||p_tx,'date',p_date,'partner_entity',t.phase5_counterparty) ORDER BY t.record_id)
 INTO v_count,v_dr,v_cr,v_partners,v_invalid,v_lines FROM public.transactions t
 WHERE t.subsidiary_id=p_entity AND t.batch_origin='import' AND t.batch_number=p_batch AND t.transaction_id=p_tx;
 IF v_count NOT BETWEEN 2 AND 1000 OR v_dr IS DISTINCT FROM v_cr OR v_dr>999999999999.99 OR v_partners>1 OR v_invalid>0 THEN
  RAISE EXCEPTION 'Original source requires manual reconciliation' USING ERRCODE='22023'; END IF;
 -- The existing journal save validates accounts and revision. Original posted ledger is immutable.
 v_result:=oneledger_draft_private.save_draft_rows(p_actor,p_entity,p_new,0,left(p_date,7),left('Reversal of import #'||p_batch||' transaction '||p_tx,500),v_lines,false);
 UPDATE oneledger_draft_private.drafts SET reverses_import_batch=p_batch,reverses_import_tx=p_tx WHERE draft_key=p_new;
 INSERT INTO public.journal_audit(batch_id,actor,action,at) VALUES((v_result->>'batch_id')::integer,p_actor,'import_reversal_draft_created',statement_timestamp()::text);
 RETURN v_result;
END $$;
REVOKE ALL ON FUNCTION oneledger_import_private.create_reversal(text,text,integer,text,uuid,text) FROM PUBLIC,anon,authenticated,service_role,oneledger_api,oneledger_fastapi;
GRANT EXECUTE ON FUNCTION oneledger_import_private.create_reversal(text,text,integer,text,uuid,text) TO oneledger_api;
COMMIT;
