-- PROPOSED: isolated Alpha 2 only, after PHASE5_REVIEW_COMMENTS_PROPOSED.sql.
BEGIN;
DO $$ BEGIN IF current_user<>'postgres' THEN RAISE EXCEPTION 'Run as reviewed postgres owner only'; END IF; END $$;
ALTER TABLE oneledger_draft_private.drafts ADD COLUMN returned_revision integer CHECK(returned_revision>0);
UPDATE oneledger_draft_private.drafts d SET returned_revision=(
 SELECT max(e.revision) FROM oneledger_draft_private.workflow_events e WHERE e.draft_key=d.draft_key AND e.action='reject')
 WHERE EXISTS(SELECT 1 FROM oneledger_draft_private.workflow_events e WHERE e.draft_key=d.draft_key AND e.action='reject')
 AND EXISTS(SELECT 1 FROM public.journal_batches b WHERE b.batch_id=d.batch_id AND b.status IN ('draft','rejected') AND b.deleted_at IS NULL);
ALTER TABLE oneledger_draft_private.drafts DROP CONSTRAINT phase5_review_reason_check;
ALTER TABLE oneledger_draft_private.drafts ADD CONSTRAINT phase5_review_reason_check
 CHECK(review_reason IS NULL OR review_reason IN ('intercompany','counterparty_required','period_locked','mapping_changed','balance_or_line_count','invalid_amount','invalid_line','account_unavailable','reversal_counterparty','returned_for_correction'));
CREATE OR REPLACE FUNCTION oneledger_draft_private.read_drafts(p_actor text,p_entity text,p_key uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE v_mode text; v_tier integer; v_result jsonb;
BEGIN
  SELECT s.account_mode,s.erp_tier INTO v_mode,v_tier FROM oneledger_draft_private.scope(p_actor,p_entity,false) s;
  SELECT COALESCE(jsonb_agg(q.item ORDER BY q.is_returned DESC,q.batch_id DESC),'[]'::jsonb) INTO v_result FROM (
    SELECT b.batch_id,(d.returned_revision IS NOT NULL) AS is_returned,jsonb_build_object(
      'draft_key',d.draft_key,'batch_id',b.batch_id,'revision',d.revision,
      'posting_month',b.posting_month,'description',b.description,'modified_at',COALESCE(b.modified_at,b.created_at),
      'status',b.status,'returned',d.returned_revision IS NOT NULL,
      'needs_correction_save',d.returned_revision IS NOT NULL AND NOT EXISTS(SELECT 1 FROM oneledger_draft_private.events se WHERE se.draft_key=d.draft_key AND se.action='saved' AND se.revision>d.returned_revision),
      'return_details',(SELECT jsonb_build_object('actor',we.actor,'comment',we.comment,'at',we.occurred_at) FROM oneledger_draft_private.workflow_events we WHERE we.draft_key=d.draft_key AND we.action='reject' ORDER BY we.revision DESC LIMIT 1),
      'counterparty',CASE WHEN d.returned_revision IS NOT NULL THEN d.counterparty ELSE NULL END
    ) || CASE WHEN p_key IS NOT NULL THEN jsonb_build_object('lines',(
      SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'account',CASE WHEN v_mode='local' THEN COALESCE(l.source_account_code,'') ELSE l.account_code END,
        'debit',l.debit_amount,'credit',l.credit_amount,'notes',l.notes,'date',l.transaction_date
      ) ORDER BY l.line_id),'[]'::jsonb)
      FROM public.journal_lines l WHERE l.batch_id=b.batch_id
    )) ELSE '{}'::jsonb END AS item
    FROM oneledger_draft_private.drafts d JOIN public.journal_batches b USING(batch_id)
    WHERE d.entity_id=p_entity AND d.account_mode=v_mode AND d.erp_tier IS NOT DISTINCT FROM v_tier
      AND b.created_by=p_actor AND b.status IN ('draft','rejected') AND b.deleted_at IS NULL
      AND (p_key IS NULL OR d.draft_key=p_key)
    ORDER BY (d.returned_revision IS NOT NULL) DESC,b.batch_id DESC LIMIT 100
  ) q;
  RETURN v_result;
END $$;

CREATE OR REPLACE FUNCTION oneledger_draft_private.save_draft(
 p_actor text,p_entity text,p_key uuid,p_expected integer,p_month text,p_description text,p_lines jsonb
) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE v_mode text; v_tier integer; v_batch integer; v_revision integer; v_old oneledger_draft_private.drafts%ROWTYPE;
  v_line jsonb; v_pos integer:=0; v_code text; v_dest text; v_source text; v_map_revision bigint;
  v_debit text; v_credit text; v_date text; v_notes text; v_action text;
  v_snapshot jsonb:='[]'::jsonb; v_when text:=statement_timestamp()::text;
BEGIN
  SELECT s.account_mode,s.erp_tier INTO v_mode,v_tier FROM oneledger_draft_private.scope(p_actor,p_entity,true) s;
  IF p_key IS NULL OR p_expected IS NULL OR p_expected NOT BETWEEN 0 AND 2147483646
     OR p_month IS NULL OR p_month !~ '^[0-9]{4}-(0[1-9]|1[0-2])$' OR left(p_month,4)='0000'
     OR p_description IS NULL OR length(p_description)>500 OR p_lines IS NULL
     OR jsonb_typeof(p_lines)<>'array' THEN
    RAISE EXCEPTION 'Invalid draft' USING ERRCODE='22023';
  END IF;
  IF jsonb_array_length(p_lines)>1000 THEN RAISE EXCEPTION 'Too many draft lines' USING ERRCODE='22023'; END IF;
  -- Serialize new UUIDs and revision checks, including concurrent creates.
  PERFORM pg_advisory_xact_lock(hashtextextended(p_key::text, 509005));
  SELECT * INTO v_old FROM oneledger_draft_private.drafts WHERE draft_key=p_key FOR UPDATE;
  IF FOUND THEN
    IF v_old.entity_id<>p_entity OR v_old.account_mode<>v_mode OR v_old.erp_tier IS DISTINCT FROM v_tier THEN
      RAISE EXCEPTION 'Draft not accessible' USING ERRCODE='42501';
    END IF;
    SELECT b.batch_id INTO v_batch FROM public.journal_batches b WHERE b.batch_id=v_old.batch_id
      AND b.created_by=p_actor AND b.status IN ('draft','rejected') AND b.deleted_at IS NULL FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Draft not accessible' USING ERRCODE='42501'; END IF;
    IF p_expected<>v_old.revision THEN RAISE EXCEPTION 'Draft changed' USING ERRCODE='OL409'; END IF;
    v_revision:=v_old.revision+1; v_action:='saved';
    -- Only this owned, revision-checked, nonposted new draft is editable.
    DELETE FROM public.journal_lines WHERE batch_id=v_batch;
    UPDATE public.journal_batches SET posting_month=p_month,description=p_description,status='draft',
      modified_by=p_actor,modified_at=v_when WHERE batch_id=v_batch;
    UPDATE oneledger_draft_private.drafts SET revision=v_revision,
      submitted_by=NULL,reviewed_by=NULL,reviewed_snapshot=NULL,review_reason=NULL,requested_from_revision=NULL WHERE draft_key=p_key;
  ELSE
    IF p_expected<>0 THEN RAISE EXCEPTION 'Draft changed' USING ERRCODE='OL409'; END IF;
    INSERT INTO public.journal_batches(posting_month,description,status,created_by,created_at,modified_by,modified_at)
     VALUES(p_month,p_description,'draft',p_actor,v_when,p_actor,v_when) RETURNING batch_id INTO v_batch;
    v_revision:=1; v_action:='created';
    INSERT INTO oneledger_draft_private.drafts(draft_key,batch_id,entity_id,account_mode,erp_tier,revision)
     VALUES(p_key,v_batch,p_entity,v_mode,v_tier,v_revision);
  END IF;

  FOR v_line IN SELECT value FROM jsonb_array_elements(p_lines) LOOP
    v_pos:=v_pos+1;
    IF jsonb_typeof(v_line)<>'object' OR NOT (v_line ?& ARRAY['account','debit','credit','notes','date'])
       OR EXISTS(SELECT 1 FROM jsonb_object_keys(v_line) AS k(key) WHERE key NOT IN ('account','debit','credit','notes','date'))
       OR EXISTS(SELECT 1 FROM jsonb_each(v_line) AS kv(key,value) WHERE jsonb_typeof(value)<>'string') THEN
      RAISE EXCEPTION 'Invalid draft line' USING ERRCODE='22023';
    END IF;
    v_code:=v_line->>'account'; v_debit:=v_line->>'debit'; v_credit:=v_line->>'credit';
    v_date:=v_line->>'date'; v_notes:=v_line->>'notes';
    IF length(v_code)>128 OR length(v_notes)>2000
       OR (v_debit<>'' AND v_debit !~ '^(0|[1-9][0-9]{0,11})([.][0-9]{1,2})?$')
       OR (v_credit<>'' AND v_credit !~ '^(0|[1-9][0-9]{0,11})([.][0-9]{1,2})?$')
       OR v_date !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' OR left(v_date,7)<>p_month THEN
      RAISE EXCEPTION 'Invalid draft line' USING ERRCODE='22023';
    END IF;
    IF to_char(v_date::date,'YYYY-MM-DD')<>v_date THEN
      RAISE EXCEPTION 'Invalid line date' USING ERRCODE='22023';
    END IF;
    IF COALESCE(NULLIF(v_debit,''),'0')::numeric>0 AND COALESCE(NULLIF(v_credit,''),'0')::numeric>0 THEN
      RAISE EXCEPTION 'Both sides are positive' USING ERRCODE='22023';
    END IF;
    v_dest:=''; v_source:=NULL; v_map_revision:=NULL;
    -- A blank code is allowed in an incomplete draft only. Unknown nonblank
    -- codes cannot be resolved or silently substituted; posting will revalidate.
    IF v_code<>'' THEN
      IF v_mode='corporate' THEN
        SELECT a.account_code INTO v_dest FROM public.corporate_accounts a
          WHERE a.account_code=v_code AND a.active=1 FOR SHARE;
      ELSE
        SELECT m.corporate_code,m.revision INTO v_dest,v_map_revision
         FROM public.tier_account_mappings m JOIN public.corporate_accounts a ON a.account_code=m.corporate_code
         WHERE m.tier=v_tier AND m.source_code=v_code AND m.revision>0 AND m.approved_by IS NOT NULL
          AND m.approved_at IS NOT NULL AND a.active=1 FOR SHARE OF m,a;
        v_source:=v_code;
      END IF;
      IF NOT FOUND THEN RAISE EXCEPTION 'Account not available for draft' USING ERRCODE='22023'; END IF;
    END IF;
    INSERT INTO public.journal_lines(batch_id,subsidiary_id,account_code,debit_amount,credit_amount,notes,
      transaction_date,transaction_id,intercompany_flag,source_account_code)
      VALUES(v_batch,p_entity,v_dest,v_debit,v_credit,v_notes,v_date,
       'J-DRAFT-'||v_batch||'-'||v_pos,0,v_source);
    v_snapshot:=v_snapshot||jsonb_build_array(v_line||jsonb_build_object('corporate_code',v_dest,'mapping_revision',v_map_revision));
  END LOOP;
  INSERT INTO public.journal_audit(batch_id,actor,action,at) VALUES(v_batch,p_actor,'draft_'||v_action,v_when);
  INSERT INTO oneledger_draft_private.events(draft_key,revision,actor,action,snapshot)
    VALUES(p_key,v_revision,p_actor,v_action,jsonb_build_object('posting_month',p_month,'description',p_description,'lines',v_snapshot));
  RETURN jsonb_build_object('draft_key',p_key,'batch_id',v_batch,'revision',v_revision);
END $$;


CREATE OR REPLACE FUNCTION oneledger_draft_private.workflow(p_actor text,p_entity text,p_key uuid,p_expected integer,
 p_action text,p_counterparty text,p_comment text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE d oneledger_draft_private.drafts%ROWTYPE; b public.journal_batches%ROWTYPE;
 mode text; tier integer; role_name text; snap jsonb; next_status text; rev integer; item jsonb;
 ledger_id integer; cp text; v_reason text; now_text text:=statement_timestamp()::text;
BEGIN
 IF p_key IS NULL OR p_expected IS NULL OR p_expected NOT BETWEEN 1 AND 2147483646
   OR p_action IS NULL OR p_action NOT IN ('submit','approve','reject','reopen','post','request_post','comment')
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
  IF p_action='post' AND b.status='approved' AND d.requested_from_revision IS NOT NULL THEN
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
   reviewed_by=NULL,reviewed_snapshot=NULL,review_reason='intercompany',requested_from_revision=CASE WHEN d.returned_revision IS NOT NULL THEN p_expected ELSE NULL END WHERE draft_key=p_key;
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
   OR (d.requested_from_revision IS NOT NULL AND b.status<>'rejected') THEN
   RAISE EXCEPTION 'Invalid reopen' USING ERRCODE='22023';
  END IF;
  next_status:='draft';
  UPDATE oneledger_draft_private.drafts SET counterparty=CASE WHEN d.returned_revision IS NOT NULL THEN d.counterparty ELSE NULL END,submitted_by=NULL,reviewed_by=NULL,
   reviewed_snapshot=NULL,review_reason=NULL,requested_from_revision=NULL WHERE draft_key=p_key;
 ELSIF p_action='post' THEN
  IF b.status NOT IN ('draft','approved') OR p_counterparty IS NOT NULL THEN
   RAISE EXCEPTION 'Journal is not eligible for posting' USING ERRCODE='22023';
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
   'can_reopen',b.created_by=p_actor AND d.requested_from_revision IS NULL AND b.status IN ('pending_review','approved'),
   'returned',d.returned_revision IS NOT NULL,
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

CREATE FUNCTION oneledger_draft_private.review_count(p_actor text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE v_role text; result jsonb;
BEGIN
 SELECT role INTO v_role FROM public.users WHERE username=p_actor AND status='approved';
 IF v_role IS NULL THEN RAISE EXCEPTION 'Invalid actor scope' USING ERRCODE='42501'; END IF;
 IF v_role NOT IN ('admin','accountant') OR (v_role<>'admin' AND NOT EXISTS(
  SELECT 1 FROM public.entity_access WHERE username=p_actor AND entity_id='992580')) THEN
  RETURN jsonb_build_object('count',0,'entities','{}'::jsonb);
 END IF;
 SELECT jsonb_build_object('count',COALESCE(sum(q.n),0),'entities',COALESCE(jsonb_object_agg(q.entity_id,q.n),'{}'::jsonb)) INTO result FROM (
 SELECT d.entity_id,count(*) AS n FROM oneledger_draft_private.drafts d JOIN public.journal_batches b USING(batch_id)
 WHERE b.deleted_at IS NULL AND (d.counterparty IS NOT NULL OR d.review_reason IS NOT NULL)
  AND b.created_by<>p_actor AND d.submitted_by IS DISTINCT FROM p_actor
  AND ((b.status='pending_review' AND b.modified_by<>p_actor)
       OR (b.status='approved' AND d.reviewed_by=p_actor))
 GROUP BY d.entity_id
 ) q;
 RETURN result;
END $$;

REVOKE ALL ON FUNCTION oneledger_draft_private.read_drafts(text,text,uuid),
 oneledger_draft_private.save_draft(text,text,uuid,integer,text,text,jsonb),
 oneledger_draft_private.workflow(text,text,uuid,integer,text,text,text),
 oneledger_draft_private.review_queue(text,text),oneledger_draft_private.review_count(text)
 FROM PUBLIC,anon,authenticated,service_role,oneledger_api,oneledger_fastapi;
GRANT EXECUTE ON FUNCTION oneledger_draft_private.read_drafts(text,text,uuid),
 oneledger_draft_private.save_draft(text,text,uuid,integer,text,text,jsonb),
 oneledger_draft_private.workflow(text,text,uuid,integer,text,text,text),
 oneledger_draft_private.review_queue(text,text),oneledger_draft_private.review_count(text) TO oneledger_api;
COMMIT;
