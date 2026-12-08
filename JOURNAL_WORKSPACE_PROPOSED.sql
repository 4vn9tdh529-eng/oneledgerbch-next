-- Proposed unified journal workspace, after verified Phase 6 + reversal migrations.
BEGIN;
DO $$ BEGIN IF current_user<>'postgres' THEN RAISE EXCEPTION 'Reviewed postgres owner required'; END IF; END $$;
CREATE FUNCTION oneledger_draft_private.search_journals(p_actor text,p_entity text,p_batch integer,p_creator text,p_period text,p_status text,p_tx text,p_edit boolean,p_offset integer,p_limit integer)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE v_role text; v_corp boolean; result jsonb;
BEGIN
 SELECT role INTO v_role FROM public.users WHERE username=p_actor AND status='approved';
 IF v_role IS NULL OR v_role NOT IN ('admin','accountant','viewer') THEN RAISE EXCEPTION 'Invalid actor' USING ERRCODE='42501'; END IF;
 v_corp:=v_role='admin' OR EXISTS(SELECT 1 FROM public.entity_access WHERE username=p_actor AND entity_id='992580');
 IF p_entity IS NOT NULL THEN PERFORM 1 FROM oneledger_draft_private.scope(p_actor,p_entity,false); END IF;
 IF p_edit IS NULL OR p_offset IS NULL OR p_offset NOT BETWEEN 0 AND 10000000 OR p_limit IS NULL OR p_limit NOT BETWEEN 10 AND 100 OR p_limit%10<>0 THEN RAISE EXCEPTION 'Invalid search' USING ERRCODE='22023'; END IF;
 WITH allowed AS (
  SELECT s.subsidiary_id entity,s.erp_tier FROM public.subsidiaries s WHERE s.subsidiary_id ~ '^(992580|5090(0[1-9]|[1-4][0-9]|50))$'
  AND (v_corp OR EXISTS(SELECT 1 FROM public.entity_access a WHERE a.username=p_actor AND a.entity_id=s.subsidiary_id))
  AND (p_entity IS NULL OR s.subsidiary_id=p_entity)
 ), manual AS (
  SELECT 'journal'::text kind,b.batch_id,a.entity,b.created_by creator,b.created_at created,b.posting_month period,b.status,
   b.description,d.draft_key,
   (v_role IN ('admin','accountant') AND b.created_by=p_actor AND b.status IN ('draft','rejected') AND d.draft_key IS NOT NULL
    AND d.account_mode=CASE WHEN v_corp THEN 'corporate' ELSE 'local' END AND d.erp_tier IS NOT DISTINCT FROM CASE WHEN v_corp THEN NULL ELSE a.erp_tier END) editable
  FROM public.journal_batches b JOIN allowed a ON EXISTS(SELECT 1 FROM public.journal_lines l WHERE l.batch_id=b.batch_id AND l.subsidiary_id=a.entity)
   OR EXISTS(SELECT 1 FROM oneledger_draft_private.drafts d0 WHERE d0.batch_id=b.batch_id AND d0.entity_id=a.entity)
  LEFT JOIN oneledger_draft_private.drafts d ON d.batch_id=b.batch_id AND d.entity_id=a.entity
  WHERE b.deleted_at IS NULL AND (b.status='posted' OR (v_role<>'viewer' AND (v_corp OR b.created_by=p_actor)))
    AND (p_tx IS NULL OR EXISTS(SELECT 1 FROM public.transactions t WHERE t.batch_origin='journal' AND t.batch_number=b.batch_id AND t.subsidiary_id=a.entity AND t.transaction_id=p_tx)
       OR EXISTS(SELECT 1 FROM public.journal_lines l WHERE l.batch_id=b.batch_id AND l.subsidiary_id=a.entity AND l.transaction_id=p_tx))
 ), imported AS (
  SELECT 'import'::text kind,b.batch_id,a.entity,b.uploaded_by creator,b.uploaded_at created,b.posting_month period,b.status,
   b.description,NULL::uuid draft_key,
   (v_role IN ('admin','accountant') AND b.uploaded_by=p_actor AND EXISTS(SELECT 1 FROM oneledger_import_private.groups g WHERE g.batch_id=b.batch_id AND g.status IN ('draft','blocked','rejected'))) editable
  FROM public.import_batches b JOIN allowed a ON a.entity=b.subsidiary_id
  WHERE (b.status='posted' OR (v_role<>'viewer' AND (v_corp OR b.uploaded_by=p_actor)) OR EXISTS(SELECT 1 FROM public.transactions t WHERE t.batch_origin='import' AND t.batch_number=b.batch_id AND t.subsidiary_id=a.entity))
    AND (p_tx IS NULL OR EXISTS(SELECT 1 FROM public.transactions t WHERE t.batch_origin='import' AND t.batch_number=b.batch_id AND t.subsidiary_id=a.entity AND t.transaction_id=p_tx)
     OR (v_role<>'viewer' AND (v_corp OR b.uploaded_by=p_actor) AND EXISTS(SELECT 1 FROM oneledger_import_private.groups g WHERE g.batch_id=b.batch_id AND g.transaction_id=p_tx)))
 ), filtered AS (
  SELECT * FROM (SELECT * FROM manual UNION ALL SELECT * FROM imported) z
  WHERE (NOT p_edit OR editable) AND (p_batch IS NULL OR batch_id=p_batch) AND (p_creator IS NULL OR creator=p_creator)
  AND (p_period IS NULL OR period=p_period) AND (p_status IS NULL OR status=p_status)
 ), page AS (
  SELECT * FROM filtered ORDER BY created DESC NULLS LAST,batch_id DESC,kind,entity LIMIT p_limit OFFSET p_offset
 )
 SELECT jsonb_build_object('total',(SELECT count(*) FROM filtered),'batches',COALESCE((SELECT jsonb_agg(to_jsonb(page) ORDER BY created DESC NULLS LAST,batch_id DESC,kind,entity) FROM page),'[]'::jsonb)) INTO result;
 RETURN result;
END $$;

CREATE FUNCTION oneledger_draft_private.journal_lookup(p_actor text,p_entity text,p_kind text,p_batch integer)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE v_mode text; v_role text; v_result jsonb; v_creator text; v_status text; v_full boolean; v_rows jsonb; v_history jsonb;
BEGIN
 SELECT account_mode INTO v_mode FROM oneledger_draft_private.scope(p_actor,p_entity,false);
 SELECT role INTO v_role FROM public.users WHERE username=p_actor AND status='approved';
 IF p_kind='journal' THEN
  SELECT b.created_by,b.status INTO v_creator,v_status FROM public.journal_batches b WHERE b.batch_id=p_batch AND b.deleted_at IS NULL
   AND (EXISTS(SELECT 1 FROM public.journal_lines l WHERE l.batch_id=b.batch_id AND l.subsidiary_id=p_entity)
     OR EXISTS(SELECT 1 FROM oneledger_draft_private.drafts d WHERE d.batch_id=b.batch_id AND d.entity_id=p_entity));
 ELSIF p_kind='import' THEN
  SELECT b.uploaded_by,b.status INTO v_creator,v_status FROM public.import_batches b WHERE b.batch_id=p_batch AND b.subsidiary_id=p_entity;
 ELSE RAISE EXCEPTION 'Invalid batch reference' USING ERRCODE='22023'; END IF;
 IF NOT FOUND THEN RAISE EXCEPTION 'Batch not accessible' USING ERRCODE='42501'; END IF;
 v_full:=v_role<>'viewer' AND (v_mode='corporate' OR v_creator=p_actor);
 IF NOT v_full AND NOT EXISTS(SELECT 1 FROM public.transactions t WHERE t.batch_origin=p_kind AND t.batch_number=p_batch AND t.subsidiary_id=p_entity) THEN RAISE EXCEPTION 'Batch not accessible' USING ERRCODE='42501'; END IF;
 IF p_kind='import' AND v_full AND EXISTS(SELECT 1 FROM oneledger_import_private.stages WHERE batch_id=p_batch) THEN
  SELECT (oneledger_import_private.read_batches(p_actor,p_entity,p_batch,0))->0 INTO v_result;
  RETURN v_result;
 END IF;
 IF p_kind='journal' AND v_full AND v_status<>'posted' THEN
  SELECT COALESCE(jsonb_agg(jsonb_build_object('id',l.line_id,'transaction_id',l.transaction_id,'account',CASE WHEN v_mode='corporate' THEN l.account_code ELSE l.source_account_code END,'debit',l.debit_amount,'credit',l.credit_amount,'date',l.transaction_date,'notes',l.notes,'partner',l.phase5_line_partner) ORDER BY l.line_id),'[]'::jsonb) INTO v_rows
  FROM public.journal_lines l WHERE l.batch_id=p_batch AND l.subsidiary_id=p_entity;
 ELSE
  SELECT COALESCE(jsonb_agg(jsonb_build_object('id',t.record_id,'transaction_id',t.transaction_id,'account',CASE WHEN v_mode='corporate' THEN t.account_code ELSE t.source_account_code END,'debit',t.debit_amount::text,'credit',t.credit_amount::text,'date',t.transaction_date,'notes',t.notes,'partner',t.phase5_counterparty) ORDER BY t.record_id),'[]'::jsonb) INTO v_rows
  FROM public.transactions t WHERE t.batch_origin=p_kind AND t.batch_number=p_batch AND t.subsidiary_id=p_entity;
 END IF;
 -- Only full authorized access exposes batch-wide history; legacy multi-entity journal history is not exposed.
 IF p_kind='journal' AND v_full AND EXISTS(SELECT 1 FROM oneledger_draft_private.drafts d WHERE d.batch_id=p_batch AND d.entity_id=p_entity) THEN
  SELECT COALESCE(jsonb_agg(jsonb_build_object('action',a.action,'actor',a.actor,'at',a.at) ORDER BY a.event_id),'[]'::jsonb) INTO v_history FROM public.journal_audit a WHERE a.batch_id=p_batch;
 ELSE v_history:='[]'::jsonb; END IF;
 RETURN jsonb_build_object('batch_id',p_batch,'entity',p_entity,'status',v_status,'creator',v_creator,'rows',v_rows,'history',v_history);
END $$;

REVOKE ALL ON FUNCTION oneledger_draft_private.search_journals(text,text,integer,text,text,text,text,boolean,integer,integer),oneledger_draft_private.journal_lookup(text,text,text,integer) FROM PUBLIC,anon,authenticated,service_role,oneledger_api,oneledger_fastapi;
GRANT EXECUTE ON FUNCTION oneledger_draft_private.search_journals(text,text,integer,text,text,text,text,boolean,integer,integer),oneledger_draft_private.journal_lookup(text,text,text,integer) TO oneledger_api;
COMMIT;
