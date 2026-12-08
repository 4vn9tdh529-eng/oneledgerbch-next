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
   OR EXISTS(SELECT 1 FROM public.transactions t WHERE t.batch_origin='journal' AND t.batch_number=b.batch_id AND t.subsidiary_id=a.entity)
  LEFT JOIN oneledger_draft_private.drafts d ON d.batch_id=b.batch_id AND d.entity_id=a.entity
  WHERE b.deleted_at IS NULL AND (b.status='posted' OR (v_role<>'viewer' AND (v_corp OR b.created_by=p_actor)))
    AND (v_role<>'viewer' OR EXISTS(SELECT 1 FROM public.transactions t
      WHERE t.batch_origin='journal' AND t.batch_number=b.batch_id AND t.subsidiary_id=a.entity))
    AND (p_tx IS NULL OR EXISTS(SELECT 1 FROM public.transactions t WHERE t.batch_origin='journal' AND t.batch_number=b.batch_id AND t.subsidiary_id=a.entity AND t.transaction_id=p_tx)
       OR (b.status<>'posted' AND EXISTS(SELECT 1 FROM public.journal_lines l WHERE l.batch_id=b.batch_id AND l.subsidiary_id=a.entity AND l.transaction_id=p_tx)))
 ), imported AS (
  SELECT 'import'::text kind,b.batch_id,a.entity,b.uploaded_by creator,b.uploaded_at created,b.posting_month period,CASE WHEN v_role='viewer' OR (NOT v_corp AND b.uploaded_by<>p_actor) THEN 'posted' ELSE b.status END status,
   b.description,NULL::uuid draft_key,
   (v_role IN ('admin','accountant') AND b.uploaded_by=p_actor AND EXISTS(SELECT 1 FROM oneledger_import_private.groups g WHERE g.batch_id=b.batch_id AND g.status IN ('draft','blocked','rejected'))) editable
  FROM public.import_batches b JOIN allowed a ON a.entity=b.subsidiary_id
  WHERE ((v_role<>'viewer' AND (v_corp OR b.uploaded_by=p_actor)) OR EXISTS(SELECT 1 FROM public.transactions t WHERE t.batch_origin='import' AND t.batch_number=b.batch_id AND t.subsidiary_id=a.entity))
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
     OR EXISTS(SELECT 1 FROM oneledger_draft_private.drafts d WHERE d.batch_id=b.batch_id AND d.entity_id=p_entity)
     OR EXISTS(SELECT 1 FROM public.transactions t WHERE t.batch_origin='journal' AND t.batch_number=b.batch_id AND t.subsidiary_id=p_entity));
 ELSIF p_kind='import' THEN
  SELECT b.uploaded_by,b.status INTO v_creator,v_status FROM public.import_batches b WHERE b.batch_id=p_batch AND b.subsidiary_id=p_entity;
 ELSE RAISE EXCEPTION 'Invalid batch reference' USING ERRCODE='22023'; END IF;
 IF NOT FOUND THEN RAISE EXCEPTION 'Batch not accessible' USING ERRCODE='42501'; END IF;
 v_full:=COALESCE(v_role<>'viewer' AND (v_mode='corporate' OR v_creator=p_actor),false);
 IF NOT v_full AND NOT EXISTS(SELECT 1 FROM public.transactions t WHERE t.batch_origin=p_kind AND t.batch_number=p_batch AND t.subsidiary_id=p_entity) THEN RAISE EXCEPTION 'Batch not accessible' USING ERRCODE='42501'; END IF;
 IF p_kind='import' AND v_full AND EXISTS(SELECT 1 FROM oneledger_import_private.stages WHERE batch_id=p_batch) THEN
  SELECT (oneledger_import_private.read_batches(p_actor,p_entity,p_batch,0))->0 INTO v_result;
 END IF;
 IF p_kind='journal' AND v_full AND v_status<>'posted' THEN
  SELECT COALESCE(jsonb_agg(jsonb_build_object('id',l.line_id,'transaction_id',l.transaction_id,'account',CASE WHEN v_mode='corporate' THEN l.account_code ELSE l.source_account_code END,'debit',l.debit_amount,'credit',l.credit_amount,'date',l.transaction_date,'notes',l.notes,'partner',l.phase5_line_partner) ORDER BY l.line_id),'[]'::jsonb) INTO v_rows
  FROM public.journal_lines l WHERE l.batch_id=p_batch AND l.subsidiary_id=p_entity;
 ELSE
  SELECT COALESCE(jsonb_agg(jsonb_build_object('id',t.record_id,'transaction_id',t.transaction_id,'account',CASE WHEN v_mode='corporate' THEN t.account_code ELSE t.source_account_code END,'debit',t.debit_amount::text,'credit',t.credit_amount::text,'date',t.transaction_date,'notes',t.notes,'partner',t.phase5_counterparty) ORDER BY t.record_id),'[]'::jsonb) INTO v_rows
  FROM public.transactions t WHERE t.batch_origin=p_kind AND t.batch_number=p_batch AND t.subsidiary_id=p_entity;
 END IF;
 IF v_result IS NOT NULL THEN
  RETURN v_result||jsonb_build_object('rows',v_rows);
 END IF;
 -- Only full authorized access exposes batch-wide history; legacy multi-entity journal history is not exposed.
 IF p_kind='journal' AND v_full AND EXISTS(SELECT 1 FROM oneledger_draft_private.drafts d WHERE d.batch_id=p_batch AND d.entity_id=p_entity) THEN
  SELECT COALESCE(jsonb_agg(jsonb_build_object('action',a.action,'actor',a.actor,'at',a.at) ORDER BY a.event_id),'[]'::jsonb) INTO v_history FROM public.journal_audit a WHERE a.batch_id=p_batch;
 ELSE v_history:='[]'::jsonb; END IF;
 RETURN jsonb_build_object('batch_id',p_batch,'entity',p_entity,'status',CASE WHEN v_full THEN v_status ELSE 'posted' END,'creator',v_creator,'rows',v_rows,'history',v_history);
END $$;

-- Correction is a new version of an unposted group, never a rewrite of the original file.
CREATE FUNCTION oneledger_import_private.correct_group(p_actor text,p_entity text,p_batch integer,p_group integer,p_revision integer,p_snapshot jsonb,p_comment text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE b public.import_batches%ROWTYPE; g oneledger_import_private.groups%ROWTYPE; s oneledger_import_private.stages%ROWTYPE; v_tier integer; v_status text;
BEGIN
 PERFORM 1 FROM oneledger_draft_private.scope(p_actor,p_entity,true);
 PERFORM pg_advisory_xact_lock(hashtextextended('import:'||p_entity,509009));
 SELECT * INTO b FROM public.import_batches WHERE batch_id=p_batch AND subsidiary_id=p_entity AND uploaded_by=p_actor FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Owned batch required' USING ERRCODE='42501'; END IF;
 SELECT * INTO s FROM oneledger_import_private.stages WHERE batch_id=p_batch FOR UPDATE;
 SELECT * INTO g FROM oneledger_import_private.groups WHERE batch_id=p_batch AND group_no=p_group FOR UPDATE;
 IF NOT FOUND OR g.status NOT IN ('draft','blocked','rejected') THEN RAISE EXCEPTION 'Editable transaction required' USING ERRCODE='42501'; END IF;
 IF g.revision<>p_revision THEN RAISE EXCEPTION 'Transaction changed' USING ERRCODE='OL409'; END IF;
 IF p_comment IS NULL OR p_comment !~ '[^[:space:]]' OR length(p_comment)>2000 OR EXISTS(SELECT 1 FROM jsonb_array_elements(s.snapshot->'issues') i WHERE i->>'code'='invalid_transaction_id' OR (NOT(i?'source_line') AND NOT(i?'transaction_id'))) THEN
  RAISE EXCEPTION 'Comment required; file-level errors require corrected CSV' USING ERRCODE='22023'; END IF;
 SELECT CASE WHEN p_entity='992580' THEN 0 ELSE erp_tier END INTO v_tier FROM public.subsidiaries WHERE subsidiary_id=p_entity FOR SHARE;
 PERFORM oneledger_import_private.validate_snapshot(p_entity,b.posting_month,v_tier,p_snapshot);
 IF EXISTS(SELECT 1 FROM public.transactions WHERE subsidiary_id=p_entity AND transaction_id=g.transaction_id) OR EXISTS(SELECT 1 FROM oneledger_import_private.claims WHERE entity=p_entity AND transaction_id=g.transaction_id) THEN RAISE EXCEPTION 'Duplicate source transaction' USING ERRCODE='OL409'; END IF;
 IF EXISTS(SELECT 1 FROM jsonb_array_elements(p_snapshot->'rows') x WHERE x->'raw'->>'transaction_id' IS DISTINCT FROM g.transaction_id)
 OR (SELECT array_agg((x->>'source_line')::integer ORDER BY (x->>'source_line')::integer) FROM jsonb_array_elements(p_snapshot->'rows') x)
 IS DISTINCT FROM (SELECT array_agg((x->>'source_line')::integer ORDER BY (x->>'source_line')::integer) FROM jsonb_array_elements(g.snapshot->'rows') x) THEN
  RAISE EXCEPTION 'Source identity or line count changed' USING ERRCODE='22023'; END IF;
 UPDATE oneledger_import_private.groups SET snapshot=p_snapshot,status='draft',revision=g.revision+1,reviewer=NULL,approved_snapshot=NULL,last_comment=p_comment WHERE batch_id=p_batch AND group_no=p_group;
 INSERT INTO oneledger_import_private.events(batch_id,group_no,revision,actor,action,comment,snapshot) VALUES(p_batch,p_group,g.revision+1,p_actor,'correct',p_comment,p_snapshot);
 UPDATE oneledger_import_private.stages SET revision=s.revision+1 WHERE batch_id=p_batch;
 INSERT INTO oneledger_import_private.events(batch_id,group_no,revision,actor,action,comment,snapshot) VALUES(p_batch,0,s.revision+1,p_actor,'group_corrected',p_comment,jsonb_build_object('group_no',p_group,'group_revision',g.revision+1));
 v_status:=oneledger_import_private.update_status(p_batch,p_actor);
 RETURN jsonb_build_object('batch_id',p_batch,'revision',g.revision+1,'status',v_status);
END $$;
REVOKE ALL ON FUNCTION oneledger_import_private.correct_group(text,text,integer,integer,integer,jsonb,text) FROM PUBLIC,anon,authenticated,service_role,oneledger_api,oneledger_fastapi;
GRANT EXECUTE ON FUNCTION oneledger_import_private.correct_group(text,text,integer,integer,integer,jsonb,text) TO oneledger_api;

CREATE OR REPLACE FUNCTION oneledger_import_private.stage(p_actor text,p_entity text,p_month text,p_filename text,p_raw bytea,p_snapshot jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE v_tier integer; v_hash text; v_batch integer; b public.import_batches%ROWTYPE; s oneledger_import_private.stages%ROWTYPE; g oneledger_import_private.groups%ROWTYPE;
 v_status text; v_rev integer; v_now text:=statement_timestamp()::text; v_group record; v_snap jsonb; v_issues jsonb; v_global jsonb; v_no integer:=0; v_dr numeric; v_cr numeric; v_tx text;
BEGIN
 PERFORM 1 FROM oneledger_draft_private.scope(p_actor,p_entity,true);
 SELECT CASE WHEN p_entity='992580' THEN 0 ELSE erp_tier END INTO v_tier FROM public.subsidiaries WHERE subsidiary_id=p_entity FOR SHARE;
 IF v_tier IS NULL OR v_tier NOT BETWEEN 0 AND 4 OR (v_tier=0 AND p_entity<>'992580') OR p_filename IS NULL OR length(p_filename) NOT BETWEEN 1 AND 255
 OR p_raw IS NULL OR octet_length(p_raw) NOT BETWEEN 1 AND 2000000 OR p_month IS NULL OR p_month !~ '^[0-9]{4}-(0[1-9]|1[0-2])$' OR left(p_month,4)='0000' THEN
  RAISE EXCEPTION 'Invalid import' USING ERRCODE='22023'; END IF;
 v_hash:=encode(sha256(p_raw),'hex');
 IF p_snapshot->>'file_sha256' IS DISTINCT FROM v_hash OR p_snapshot->>'entity' IS DISTINCT FROM p_entity
 OR p_snapshot->>'posting_month' IS DISTINCT FROM p_month OR p_snapshot->>'erp_tier' IS DISTINCT FROM v_tier::text
 OR jsonb_typeof(p_snapshot->'rows') IS DISTINCT FROM 'array' OR jsonb_array_length(p_snapshot->'rows') NOT BETWEEN 1 AND 5000
 OR jsonb_typeof(p_snapshot->'issues') IS DISTINCT FROM 'array'
 OR EXISTS(SELECT 1 FROM jsonb_array_elements(p_snapshot->'rows') x GROUP BY x->>'source_line' HAVING count(*)>1) THEN
  RAISE EXCEPTION 'Invalid staged snapshot' USING ERRCODE='22023'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended('import:'||p_entity,509009));
 SELECT * INTO b FROM public.import_batches WHERE subsidiary_id=p_entity AND file_sha256=v_hash FOR UPDATE;
 IF FOUND THEN
  SELECT * INTO s FROM oneledger_import_private.stages WHERE batch_id=b.batch_id FOR UPDATE;
  IF NOT FOUND OR b.uploaded_by<>p_actor OR b.posting_month<>p_month THEN RAISE EXCEPTION 'File already exists' USING ERRCODE='OL409'; END IF;
  IF s.raw_file IS DISTINCT FROM p_raw THEN RAISE EXCEPTION 'File changed' USING ERRCODE='OL409'; END IF;
  IF s.snapshot=p_snapshot AND NOT EXISTS(SELECT 1 FROM oneledger_import_private.groups WHERE batch_id=b.batch_id AND status IN ('rejected','blocked')) THEN
   RETURN jsonb_build_object('batch_id',b.batch_id,'revision',s.revision,'status',b.status,'replayed',true,
    'editable',EXISTS(SELECT 1 FROM oneledger_import_private.groups g0
     WHERE g0.batch_id=b.batch_id AND g0.status IN ('draft','blocked','rejected'))); END IF;
  v_batch:=b.batch_id; v_rev:=s.revision+1;
 ELSE
  v_rev:=1;
  INSERT INTO public.import_batches(subsidiary_id,erp_tier,filename,file_sha256,uploaded_by,uploaded_at,status,line_count,total_debits,total_credits,posting_month,description,modified_by,modified_at)
  VALUES(p_entity,v_tier,p_filename,v_hash,p_actor,v_now,'draft',jsonb_array_length(p_snapshot->'rows'),'0','0',p_month,'OneLedger CSV import',p_actor,v_now)
  RETURNING batch_id INTO v_batch;
 END IF;
 INSERT INTO oneledger_import_private.stages(batch_id,raw_file,snapshot,revision) VALUES(v_batch,p_raw,p_snapshot,v_rev)
 ON CONFLICT(batch_id) DO UPDATE SET snapshot=EXCLUDED.snapshot,revision=EXCLUDED.revision;
 UPDATE public.import_batches SET erp_tier=v_tier,line_count=jsonb_array_length(p_snapshot->'rows'),total_debits=((p_snapshot->>'total_debit_minor')::numeric/100)::text,
 total_credits=((p_snapshot->>'total_credit_minor')::numeric/100)::text WHERE batch_id=v_batch;
 -- Unidentifiable source ID or global issue blocks all groups: cannot know which transaction is incomplete.
 SELECT COALESCE(jsonb_agg(i),'[]'::jsonb) INTO v_global FROM jsonb_array_elements(p_snapshot->'issues') i
 WHERE (NOT(i ? 'source_line') AND NOT(i ? 'transaction_id')) OR i->>'code'='invalid_transaction_id';
 FOR v_group IN SELECT x->'raw'->>'transaction_id' AS tx,jsonb_agg(x ORDER BY (x->>'source_line')::integer) AS rows,
  min((x->>'source_line')::integer) AS first_line FROM jsonb_array_elements(p_snapshot->'rows') x
  GROUP BY x->'raw'->>'transaction_id' ORDER BY min((x->>'source_line')::integer) LOOP
  v_no:=v_no+1; v_tx:=COALESCE(v_group.tx,'');
  SELECT COALESCE(jsonb_agg(i),'[]'::jsonb) INTO v_issues FROM jsonb_array_elements(p_snapshot->'issues') i
   WHERE i->>'transaction_id'=v_tx OR EXISTS(SELECT 1 FROM jsonb_array_elements(v_group.rows) x WHERE x->>'source_line'=i->>'source_line');
  v_issues:=v_issues||v_global;
  SELECT COALESCE(sum((x->>'debit_minor')::numeric),0),COALESCE(sum((x->>'credit_minor')::numeric),0) INTO v_dr,v_cr FROM jsonb_array_elements(v_group.rows) x;
  IF EXISTS(SELECT 1 FROM public.transactions WHERE subsidiary_id=p_entity AND transaction_id=v_tx)
   OR EXISTS(SELECT 1 FROM oneledger_import_private.claims WHERE entity=p_entity AND transaction_id=v_tx) THEN
    v_issues:=v_issues||jsonb_build_array(jsonb_build_object('transaction_id',v_tx,'code','duplicate_source_transaction'));
  END IF;
  v_snap:=jsonb_build_object('entity',p_entity,'posting_month',p_month,'erp_tier',v_tier,'rows',v_group.rows,'issues',v_issues,
   'validation_passed',jsonb_array_length(v_issues)=0,'total_debit_minor',v_dr,'total_credit_minor',v_cr,
   'requires_review',EXISTS(SELECT 1 FROM jsonb_array_elements(v_group.rows) x WHERE x->'intercompany'='true'::jsonb));
  SELECT * INTO g FROM oneledger_import_private.groups WHERE batch_id=v_batch AND group_no=v_no FOR UPDATE;
  IF FOUND THEN
   IF g.transaction_id IS DISTINCT FROM v_tx THEN RAISE EXCEPTION 'File grouping changed' USING ERRCODE='OL409'; END IF;
   IF g.status IN ('posted','approved','pending_review','dismissed') OR EXISTS(SELECT 1 FROM oneledger_import_private.events e WHERE e.batch_id=v_batch AND e.group_no=v_no AND e.action='correct') THEN CONTINUE; END IF;
   UPDATE oneledger_import_private.groups SET snapshot=v_snap,status=CASE WHEN v_snap->'validation_passed'='true'::jsonb THEN 'draft' ELSE 'blocked' END,
    revision=g.revision+1,reviewer=NULL,approved_snapshot=NULL,last_comment='' WHERE batch_id=v_batch AND group_no=v_no;
   INSERT INTO oneledger_import_private.events(batch_id,group_no,revision,actor,action,snapshot) VALUES(v_batch,v_no,g.revision+1,p_actor,'revalidate',v_snap);
  ELSE
   INSERT INTO oneledger_import_private.groups(batch_id,group_no,transaction_id,snapshot,status,revision)
    VALUES(v_batch,v_no,v_tx,v_snap,CASE WHEN v_snap->'validation_passed'='true'::jsonb THEN 'draft' ELSE 'blocked' END,1);
   INSERT INTO oneledger_import_private.events(batch_id,group_no,revision,actor,action,snapshot) VALUES(v_batch,v_no,1,p_actor,'stage',v_snap);
  END IF;
 END LOOP;
 IF EXISTS(SELECT 1 FROM oneledger_import_private.groups WHERE batch_id=v_batch AND group_no>v_no) THEN RAISE EXCEPTION 'File grouping changed' USING ERRCODE='OL409'; END IF;
 INSERT INTO oneledger_import_private.events(batch_id,group_no,revision,actor,action,snapshot) VALUES(v_batch,0,v_rev,p_actor,'stage',p_snapshot);
 v_status:=oneledger_import_private.update_status(v_batch,p_actor);
 RETURN jsonb_build_object('batch_id',v_batch,'revision',v_rev,'status',v_status,
  'editable',EXISTS(SELECT 1 FROM oneledger_import_private.groups g0
   WHERE g0.batch_id=v_batch AND g0.status IN ('draft','blocked','rejected')));
END $$;


CREATE FUNCTION oneledger_import_private.read_batches(p_actor text,p_entity text,p_batch integer,p_offset integer,p_limit integer,p_review boolean)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE v_mode text; result jsonb;
BEGIN
 SELECT account_mode INTO v_mode FROM oneledger_draft_private.scope(p_actor,p_entity,false);
 IF p_limit IS NULL OR p_limit NOT BETWEEN 10 AND 100 OR p_limit%10<>0 OR p_offset IS NULL OR p_offset NOT BETWEEN 0 AND 10000000 THEN RAISE EXCEPTION 'Invalid page' USING ERRCODE='22023'; END IF;
 SELECT COALESCE(jsonb_agg(z.item ORDER BY z.batch_id DESC),'[]'::jsonb) INTO result FROM (
 SELECT b.batch_id,jsonb_build_object('batch_id',b.batch_id,'filename',b.filename,'entity',b.subsidiary_id,'period',b.posting_month,
 'status',b.status,'revision',s.revision,'uploader',b.uploaded_by,'comment','','line_count',b.line_count,
 'total_debits',b.total_debits,'total_credits',b.total_credits,'requires_review',s.snapshot->'requires_review','own',b.uploaded_by=p_actor,
 'corporate',v_mode='corporate','issue_count',(SELECT COALESCE(sum(greatest(1,jsonb_array_length(g.snapshot->'issues'))),0) FROM oneledger_import_private.groups g WHERE g.batch_id=b.batch_id AND g.status='blocked'),
 'group_counts',(SELECT COALESCE(jsonb_object_agg(c.status,c.n),'{}'::jsonb) FROM (SELECT g.status,count(*) n FROM oneledger_import_private.groups g WHERE g.batch_id=b.batch_id GROUP BY g.status)c),
 'total_batches',count(*) OVER()) || CASE WHEN p_batch IS NULL THEN '{}'::jsonb ELSE jsonb_build_object('groups',
 (SELECT COALESCE(jsonb_agg(jsonb_build_object('group_no',g.group_no,'transaction_id',g.transaction_id,'status',g.status,'revision',g.revision,
 'reviewer',g.reviewer,'comment',g.last_comment,'issues',g.snapshot->'issues','requires_review',g.snapshot->'requires_review',
 'rows',(SELECT COALESCE(jsonb_agg(CASE WHEN v_mode='corporate' THEN x ELSE x-'corporate_code'-'mapping_revision' END ORDER BY (x->>'source_line')::integer),'[]'::jsonb) FROM jsonb_array_elements(g.snapshot->'rows') x),
 'history',(SELECT COALESCE(jsonb_agg(jsonb_build_object('action',e.action,'actor',e.actor,'at',e.occurred_at,'comment',e.comment) ORDER BY e.revision),'[]'::jsonb) FROM oneledger_import_private.events e WHERE e.batch_id=g.batch_id AND e.group_no=g.group_no)
 ) ORDER BY g.group_no),'[]'::jsonb) FROM oneledger_import_private.groups g WHERE g.batch_id=b.batch_id),
 'history',(SELECT COALESCE(jsonb_agg(jsonb_build_object('action',e.action,'actor',e.actor,'at',e.occurred_at,'comment',e.comment) ORDER BY e.revision),'[]'::jsonb) FROM oneledger_import_private.events e WHERE e.batch_id=b.batch_id AND e.group_no=0)) END AS item
 FROM public.import_batches b JOIN oneledger_import_private.stages s USING(batch_id)
 WHERE b.subsidiary_id=p_entity AND (b.uploaded_by=p_actor OR v_mode='corporate')
 AND (p_batch IS NULL OR b.batch_id=p_batch) AND (p_batch IS NOT NULL OR NOT p_review OR EXISTS(SELECT 1 FROM oneledger_import_private.groups g WHERE g.batch_id=b.batch_id AND g.status IN ('blocked','pending_review','approved','rejected'))) ORDER BY b.batch_id DESC LIMIT p_limit OFFSET CASE WHEN p_batch IS NULL THEN p_offset ELSE 0 END) z;
 RETURN result;
END $$;

REVOKE ALL ON FUNCTION oneledger_import_private.read_batches(text,text,integer,integer,integer,boolean) FROM PUBLIC,anon,authenticated,service_role,oneledger_api,oneledger_fastapi;
GRANT EXECUTE ON FUNCTION oneledger_import_private.read_batches(text,text,integer,integer,integer,boolean) TO oneledger_api;
REVOKE ALL ON FUNCTION oneledger_draft_private.search_journals(text,text,integer,text,text,text,text,boolean,integer,integer),oneledger_draft_private.journal_lookup(text,text,text,integer) FROM PUBLIC,anon,authenticated,service_role,oneledger_api,oneledger_fastapi;
GRANT EXECUTE ON FUNCTION oneledger_draft_private.search_journals(text,text,integer,text,text,text,text,boolean,integer,integer),oneledger_draft_private.journal_lookup(text,text,text,integer) TO oneledger_api;
COMMIT;
