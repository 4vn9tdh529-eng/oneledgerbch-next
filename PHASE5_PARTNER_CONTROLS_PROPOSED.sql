-- PROPOSED: apply to an isolated Alpha 2 copy AFTER PHASE5_PARTNERS_PROPOSED.sql.
-- Correct two controls reproduced in Codex local UAT. No historical row changes.
BEGIN;
DO $$ BEGIN IF current_user<>'postgres' THEN RAISE EXCEPTION 'Run as reviewed postgres owner only'; END IF; END $$;
CREATE OR REPLACE FUNCTION oneledger_draft_private.validated_snapshot(p_key uuid,p_counterparty text)
RETURNS jsonb LANGUAGE plpgsql SET search_path=pg_catalog AS $$
DECLARE d oneledger_draft_private.drafts%ROWTYPE; b public.journal_batches%ROWTYPE;
 l public.journal_lines%ROWTYPE; saved jsonb; old_line jsonb;
 result jsonb:='[]'::jsonb; original_rows jsonb; original_line jsonb; required_cp text; reversed_record integer; pos integer:=0; dr numeric:=0; cr numeric:=0;
 vd numeric; vc numeric; mr bigint; dest text; requires_ic boolean:=false;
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
    'debit',t.debit_amount,'credit',t.credit_amount) ORDER BY t.record_id)
   INTO original_rows FROM public.transactions t WHERE t.batch_origin='journal' AND t.batch_number=d.reverses_batch_id
   AND t.subsidiary_id=d.entity_id;
  IF original_rows IS NULL THEN RAISE EXCEPTION 'Original ledger missing' USING ERRCODE='22023'; END IF;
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
  IF d.reverses_batch_id IS NOT NULL THEN
   original_line:=original_rows->(pos-1);
   IF original_line IS NULL OR l.account_code IS DISTINCT FROM original_line->>'account'
    OR vd IS DISTINCT FROM (original_line->>'credit')::numeric
    OR vc IS DISTINCT FROM (original_line->>'debit')::numeric THEN
    RAISE EXCEPTION 'Reversal must exactly offset original lines' USING ERRCODE='22023';
   END IF;
   reversed_record:=(original_line->>'record_id')::integer;
  END IF;
  requires_ic:=requires_ic OR (SELECT a.phase5_intercompany FROM public.corporate_accounts a WHERE a.account_code=l.account_code);
  dr:=dr+vd; cr:=cr+vc;
  result:=result||jsonb_build_array(jsonb_build_object('line_id',l.line_id,'account',l.account_code,
   'source',l.source_account_code,'mapping_revision',mr,'reverses_record_id',reversed_record,'debit',vd,'credit',vc,'date',l.transaction_date,'notes',l.notes));
 END LOOP;
 IF pos<2 OR pos>1000 OR pos<>jsonb_array_length(saved->'lines') OR dr<>cr OR dr>999999999999.99 THEN
  RAISE EXCEPTION 'Journal must balance and contain at least two valid lines' USING ERRCODE='22023';
 END IF;
 IF d.reverses_batch_id IS NOT NULL AND pos<>jsonb_array_length(original_rows) THEN
  RAISE EXCEPTION 'Reversal must cover all original lines' USING ERRCODE='22023';
 END IF;
 -- Saved manual designation is a financial control, not only a routing hint.
 IF (requires_ic OR COALESCE(d.saved_intercompany,false) OR d.saved_partner IS NOT NULL) AND p_counterparty IS NULL THEN
  RAISE EXCEPTION 'Intercompany counterparty required' USING ERRCODE='OL422';
 END IF;
 RETURN jsonb_build_object('entity',d.entity_id,'period',b.posting_month,'description',b.description,
  'counterparty',p_counterparty,'reverses_batch_id',d.reverses_batch_id,'total',dr,'lines',result);
END $$;


CREATE OR REPLACE FUNCTION oneledger_draft_private.workflow(p_actor text,p_entity text,p_key uuid,p_expected integer,
 p_action text,p_counterparty text,p_comment text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE d oneledger_draft_private.drafts%ROWTYPE; b public.journal_batches%ROWTYPE;
 mode text; tier integer; role_name text; snap jsonb; next_status text; rev integer; item jsonb;
 ledger_id integer; cp text; v_reason text; now_text text:=statement_timestamp()::text;
BEGIN
 IF p_key IS NULL OR p_expected IS NULL OR p_expected NOT BETWEEN 1 AND 2147483646
   OR p_action IS NULL OR p_action NOT IN ('submit','approve','reject','reopen','post','request_post','comment','identify_partner')
   OR p_comment IS NULL OR length(p_comment)>2000 THEN RAISE EXCEPTION 'Invalid action' USING ERRCODE='22023'; END IF;
 SELECT s.account_mode,s.erp_tier INTO mode,tier FROM oneledger_draft_private.scope(p_actor,p_entity,true) s;
 PERFORM pg_advisory_xact_lock(hashtextextended(p_key::text,509005));
 SELECT * INTO d FROM oneledger_draft_private.drafts WHERE draft_key=p_key AND entity_id=p_entity FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Journal not accessible' USING ERRCODE='42501'; END IF;
 SELECT * INTO b FROM public.journal_batches WHERE batch_id=d.batch_id AND deleted_at IS NULL FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Journal not accessible' USING ERRCODE='42501'; END IF;
 -- Discussion is append-only, without changing any financial revision or approval.
 IF p_action='comment' THEN
  IF p_counterparty IS NOT NULL OR p_comment !~ '[^[:space:]]' THEN
   RAISE EXCEPTION 'A nonempty comment is required' USING ERRCODE='22023';
  END IF;
  IF NOT ((b.created_by=p_actor AND mode=d.account_mode AND tier IS NOT DISTINCT FROM d.erp_tier)
    OR (mode='corporate' AND (b.status='posted' OR (b.status IN ('pending_review','approved','rejected')
      AND (d.counterparty IS NOT NULL OR d.review_reason IS NOT NULL))))) THEN
   RAISE EXCEPTION 'Journal not accessible' USING ERRCODE='42501';
  END IF;
  IF p_expected<>d.revision THEN RAISE EXCEPTION 'Journal changed' USING ERRCODE='OL409'; END IF;
  INSERT INTO oneledger_draft_private.review_comments(draft_key,journal_revision,actor,comment)
   VALUES(p_key,d.revision,p_actor,p_comment);
  RETURN jsonb_build_object('batch_id',b.batch_id,'revision',d.revision,'status',b.status,'comment_saved',true);
 END IF;
 -- Resolve only a missing counterparty, without changing financial lines or approving.
 IF p_action='identify_partner' THEN
  IF mode<>'corporate' OR p_actor=b.created_by OR p_actor IS NOT DISTINCT FROM d.submitted_by
   OR p_actor=b.modified_by OR b.status<>'pending_review' OR d.review_reason IS DISTINCT FROM 'counterparty_required'
   OR d.counterparty IS NOT NULL OR p_counterparty IS NULL OR p_comment !~ '[^[:space:]]' THEN
   RAISE EXCEPTION 'Independent partner verification required' USING ERRCODE='42501';
  END IF;
  IF p_expected<>d.revision THEN RAISE EXCEPTION 'Journal changed' USING ERRCODE='OL409'; END IF;
  PERFORM 1 FROM oneledger_draft_private.scope(p_actor,p_counterparty,true);
  snap:=oneledger_draft_private.validated_snapshot(p_key,p_counterparty);
  rev:=d.revision+1;
  UPDATE oneledger_draft_private.drafts SET counterparty=p_counterparty,review_reason='intercompany',revision=rev,
   reviewed_by=NULL,reviewed_snapshot=NULL WHERE draft_key=p_key;
  INSERT INTO public.journal_audit(batch_id,actor,action,at) VALUES(b.batch_id,p_actor,'workflow_submit',now_text);
  INSERT INTO oneledger_draft_private.workflow_events(draft_key,revision,actor,action,comment,snapshot)
   VALUES(p_key,rev,p_actor,'submit',left('Counterparty verified: '||p_counterparty||'. '||p_comment,2000),snap);
  RETURN jsonb_build_object('batch_id',b.batch_id,'revision',rev,'status',b.status,'review_reason','intercompany');
 END IF;
 IF p_action IN ('approve','reject') OR (p_action='post' AND b.status IN ('approved','posted') AND d.reviewed_by=p_actor AND b.created_by<>p_actor) THEN
  -- HQ/accounting review authority. A subsidiary maker cannot review.
  SELECT u.role INTO role_name FROM public.users u WHERE u.username=p_actor AND u.status='approved' FOR SHARE;
  IF mode<>'corporate' OR role_name NOT IN ('admin','accountant') OR p_actor=b.created_by
    OR p_actor=d.submitted_by OR p_counterparty IS NOT NULL
    OR (p_action IN ('approve','reject') AND (p_actor=b.modified_by OR b.status<>'pending_review' OR btrim(p_comment)='')) THEN
   RAISE EXCEPTION 'Independent reviewer required' USING ERRCODE='42501';
  END IF;
  IF d.counterparty IS NOT NULL THEN
   PERFORM 1 FROM oneledger_draft_private.scope(p_actor,d.counterparty,true);
  END IF;
 ELSE
  IF p_actor<>b.created_by OR mode<>d.account_mode OR tier IS DISTINCT FROM d.erp_tier THEN
   RAISE EXCEPTION 'Journal not accessible' USING ERRCODE='42501';
  END IF;
  IF p_action='post' AND b.status='approved' AND (d.requested_from_revision IS NOT NULL OR d.saved_intercompany IS NOT NULL OR d.saved_partner IS NOT NULL OR d.returned_revision IS NOT NULL) THEN
   RAISE EXCEPTION 'Independent reviewer must finalize this journal' USING ERRCODE='42501';
  END IF;
 END IF;
 -- A retry after a lost successful posting response returns the same batch.
 IF p_action IN ('post','request_post') AND b.status='posted' AND b.posted_by=p_actor
    AND d.posted_from_revision=p_expected AND p_counterparty IS NULL THEN
  RETURN jsonb_build_object('batch_id',b.batch_id,'revision',d.revision,'status','posted','replayed',true);
 END IF;
 IF p_action='request_post' AND b.status='pending_review' AND d.submitted_by=p_actor
    AND d.requested_from_revision=p_expected AND d.counterparty IS NOT DISTINCT FROM p_counterparty THEN
  RETURN jsonb_build_object('batch_id',b.batch_id,'revision',d.revision,'status','pending_review','review_reason',d.review_reason,'replayed',true);
 END IF;
 IF p_expected<>d.revision THEN RAISE EXCEPTION 'Journal changed' USING ERRCODE='OL409'; END IF;
 rev:=d.revision+1;
 IF b.status='draft' AND p_action IN ('request_post','submit') AND d.saved_intercompany IS NOT NULL
   AND p_counterparty IS DISTINCT FROM d.saved_partner THEN
  RAISE EXCEPTION 'Save current partner selection first' USING ERRCODE='OL409';
 END IF;
 IF p_action IN ('request_post','submit') AND d.returned_revision IS NOT NULL AND NOT EXISTS(
  SELECT 1 FROM oneledger_draft_private.events e WHERE e.draft_key=p_key AND e.action='saved' AND e.revision>d.returned_revision) THEN
  RAISE EXCEPTION 'Save returned journal before resubmission' USING ERRCODE='OL409';
 END IF;
 IF p_action='request_post' THEN
  IF b.status<>'draft' THEN RAISE EXCEPTION 'Only a draft can be submitted for posting' USING ERRCODE='22023'; END IF;
  IF p_counterparty IS NOT NULL THEN
   IF p_counterparty=p_entity OR p_counterparty !~ '^(992580|5090(0[1-9]|[1-4][0-9]|50))$' THEN
    RAISE EXCEPTION 'Invalid counterparty' USING ERRCODE='22023';
   END IF;
   PERFORM 1 FROM public.subsidiaries WHERE subsidiary_id=p_counterparty FOR SHARE;
   IF NOT FOUND THEN RAISE EXCEPTION 'Invalid counterparty' USING ERRCODE='22023'; END IF;
  END IF;
  -- Only known validation failures become review items. Unexpected errors propagate.
  BEGIN
   snap:=oneledger_draft_private.validated_snapshot(p_key,p_counterparty);
  EXCEPTION
   WHEN SQLSTATE 'OL422' THEN v_reason:='counterparty_required';
   WHEN SQLSTATE 'OL423' THEN v_reason:='period_locked';
   WHEN SQLSTATE 'OL409' THEN
    IF SQLERRM='Mapping changed; reopen and resave draft' THEN v_reason:='mapping_changed';
    ELSE RAISE; END IF;
   WHEN SQLSTATE '22023' THEN
    CASE SQLERRM
     WHEN 'Journal must balance and contain at least two valid lines' THEN v_reason:='balance_or_line_count';
     WHEN 'Exactly one positive amount required' THEN v_reason:='invalid_amount';
     WHEN 'Invalid or changed journal line' THEN v_reason:='invalid_line';
     WHEN 'Account unavailable' THEN v_reason:='account_unavailable';
     WHEN 'Reversal must use original counterparty' THEN v_reason:='reversal_counterparty';
     ELSE RAISE;
    END CASE;
  END;
  IF v_reason IS NULL AND p_counterparty IS NULL AND d.returned_revision IS NULL THEN
   RETURN oneledger_draft_private.workflow(p_actor,p_entity,p_key,p_expected,'post',NULL,p_comment);
  END IF;
  v_reason:=COALESCE(v_reason,CASE WHEN p_counterparty IS NOT NULL THEN 'intercompany' ELSE 'returned_for_correction' END);
  next_status:='pending_review';
  UPDATE oneledger_draft_private.drafts SET counterparty=p_counterparty,submitted_by=p_actor,
   reviewed_by=NULL,reviewed_snapshot=NULL,review_reason=v_reason,requested_from_revision=p_expected WHERE draft_key=p_key;
  p_action:='submit';
  p_comment:=left('Posting requested; review reason: '||v_reason||'. '||p_comment,2000);
 ELSIF p_action='submit' THEN
  IF b.status<>'draft' OR p_counterparty IS NULL THEN RAISE EXCEPTION 'Submit a draft with counterparty' USING ERRCODE='22023'; END IF;
  snap:=oneledger_draft_private.validated_snapshot(p_key,p_counterparty);
  next_status:='pending_review';
  UPDATE oneledger_draft_private.drafts SET counterparty=p_counterparty,submitted_by=p_actor,
   reviewed_by=NULL,reviewed_snapshot=NULL,review_reason='intercompany',requested_from_revision=CASE WHEN d.saved_intercompany IS NOT NULL OR d.saved_partner IS NOT NULL OR d.returned_revision IS NOT NULL THEN p_expected ELSE NULL END WHERE draft_key=p_key;
 ELSIF p_action='approve' THEN
  snap:=oneledger_draft_private.validated_snapshot(p_key,d.counterparty);
  IF snap IS DISTINCT FROM (SELECT e.snapshot FROM oneledger_draft_private.workflow_events e
    WHERE e.draft_key=p_key AND e.action='submit' ORDER BY e.revision DESC LIMIT 1) THEN
   RAISE EXCEPTION 'Submitted content changed' USING ERRCODE='OL409';
  END IF;
  next_status:='approved';
  UPDATE oneledger_draft_private.drafts SET reviewed_by=p_actor,reviewed_snapshot=snap WHERE draft_key=p_key;
 ELSIF p_action='reject' THEN
  next_status:='rejected';
  UPDATE oneledger_draft_private.drafts SET reviewed_by=p_actor,reviewed_snapshot=NULL,returned_revision=rev WHERE draft_key=p_key;
 ELSIF p_action='reopen' THEN
  IF b.status NOT IN ('pending_review','approved','rejected') OR p_counterparty IS NOT NULL OR btrim(p_comment)=''
   OR ((d.requested_from_revision IS NOT NULL OR d.saved_intercompany IS NOT NULL OR d.saved_partner IS NOT NULL) AND b.status<>'rejected') THEN
   RAISE EXCEPTION 'Invalid reopen' USING ERRCODE='22023';
  END IF;
  next_status:='draft';
  UPDATE oneledger_draft_private.drafts SET counterparty=CASE WHEN d.returned_revision IS NOT NULL THEN d.counterparty ELSE NULL END,submitted_by=NULL,reviewed_by=NULL,
   reviewed_snapshot=NULL,review_reason=NULL,requested_from_revision=NULL WHERE draft_key=p_key;
 ELSIF p_action='post' THEN
  IF b.status NOT IN ('draft','approved') OR p_counterparty IS NOT NULL THEN
   RAISE EXCEPTION 'Journal is not eligible for posting' USING ERRCODE='22023';
  END IF;
  IF b.status='draft' AND (COALESCE(d.saved_intercompany,false) OR d.saved_partner IS NOT NULL) THEN
   RAISE EXCEPTION 'Intercompany journal requires independent review' USING ERRCODE='OL422';
  END IF;
  IF b.status='draft' AND d.returned_revision IS NOT NULL THEN
   RAISE EXCEPTION 'Returned journal requires independent review' USING ERRCODE='OL409';
  END IF;
  cp:=CASE WHEN b.status='approved' THEN d.counterparty ELSE NULL END;
  snap:=oneledger_draft_private.validated_snapshot(p_key,cp);
  IF b.status='approved' AND (d.reviewed_by IS NULL OR d.reviewed_by=b.created_by
    OR d.reviewed_snapshot IS DISTINCT FROM snap) THEN
   RAISE EXCEPTION 'Current approval required' USING ERRCODE='OL409';
  END IF;
  -- All writes below execute in this ONE transaction. Any exception aborts all.
  FOR item IN SELECT value FROM jsonb_array_elements(snap->'lines') LOOP
   INSERT INTO public.transactions(subsidiary_id,transaction_id,account_code,debit_amount,credit_amount,
    transaction_date,user_id,intercompany_flag,batch_origin,batch_number,notes,posting_month,
    source_account_code,posted_by,posted_at,phase5_mapping_revision,phase5_counterparty,phase5_reverses_record_id)
   VALUES(d.entity_id,'J-'||d.batch_id||'-'||(item->>'line_id'),item->>'account',
    (item->>'debit')::numeric,(item->>'credit')::numeric,item->>'date',b.created_by,
    CASE WHEN cp IS NULL THEN 0 ELSE 1 END,'journal',d.batch_id,item->>'notes',b.posting_month,
    item->>'source',p_actor,now_text,(item->>'mapping_revision')::bigint,cp,(item->>'reverses_record_id')::integer)
   RETURNING record_id INTO ledger_id;
   INSERT INTO public.ledger_links(source_type,source_batch_id,line_id,transaction_record_id)
    VALUES('journal',d.batch_id,(item->>'line_id')::integer,ledger_id);
  END LOOP;
  next_status:='posted';
  UPDATE public.journal_batches SET posted_by=p_actor,posted_at=now_text WHERE batch_id=b.batch_id;
  UPDATE oneledger_draft_private.drafts SET posted_from_revision=p_expected WHERE draft_key=p_key;
 END IF;
 UPDATE public.journal_batches SET status=next_status,modified_by=p_actor,modified_at=now_text WHERE batch_id=b.batch_id;
 UPDATE oneledger_draft_private.drafts SET revision=rev WHERE draft_key=p_key;
 INSERT INTO public.journal_audit(batch_id,actor,action,at) VALUES(b.batch_id,p_actor,'workflow_'||p_action,now_text);
 INSERT INTO oneledger_draft_private.workflow_events(draft_key,revision,actor,action,comment,snapshot)
 VALUES(p_key,rev,p_actor,p_action,p_comment,snap);
 RETURN jsonb_build_object('batch_id',b.batch_id,'revision',rev,'status',next_status,'review_reason',COALESCE(v_reason,d.review_reason),'replayed',false);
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
   'can_identify_partner',mode='corporate' AND role_name IN ('admin','accountant') AND b.status='pending_review' AND d.review_reason='counterparty_required' AND d.counterparty IS NULL AND b.created_by<>p_actor AND d.submitted_by IS DISTINCT FROM p_actor AND b.modified_by<>p_actor,
   'own',b.created_by=p_actor,'reverses_batch_id',d.reverses_batch_id,
   'can_comment',role_name IN ('admin','accountant'),
   'can_reverse',mode='corporate' AND role_name IN ('admin','accountant') AND b.status='posted' AND d.reverses_batch_id IS NULL,
   'can_review',mode='corporate' AND role_name IN ('admin','accountant') AND b.created_by<>p_actor AND d.submitted_by IS DISTINCT FROM p_actor AND b.modified_by<>p_actor AND b.status='pending_review',
   'lines',(SELECT COALESCE(jsonb_agg(jsonb_build_object('account',
     CASE WHEN mode='local' THEN l.source_account_code ELSE l.account_code END,
     'debit',l.debit_amount,'credit',l.credit_amount,'date',l.transaction_date,'notes',l.notes) ORDER BY l.line_id),'[]'::jsonb)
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


REVOKE ALL ON FUNCTION oneledger_draft_private.validated_snapshot(uuid,text),
 oneledger_draft_private.workflow(text,text,uuid,integer,text,text,text),oneledger_draft_private.review_queue(text,text)
 FROM PUBLIC,anon,authenticated,service_role,oneledger_api,oneledger_fastapi;
GRANT EXECUTE ON FUNCTION oneledger_draft_private.workflow(text,text,uuid,integer,text,text,text),
 oneledger_draft_private.review_queue(text,text) TO oneledger_api;
COMMIT;
