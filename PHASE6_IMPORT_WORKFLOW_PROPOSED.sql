-- PROPOSED Alpha 2 only; after Phase 5 line partners and Phase 7/8 reporting.
BEGIN;
DO $$ BEGIN IF current_user<>'postgres' THEN RAISE EXCEPTION 'Reviewed postgres owner required'; END IF; END $$;
CREATE SCHEMA oneledger_import_private AUTHORIZATION postgres;
REVOKE ALL ON SCHEMA oneledger_import_private FROM PUBLIC,anon,authenticated,service_role,oneledger_api,oneledger_fastapi;
CREATE TABLE oneledger_import_private.stages (
 batch_id integer PRIMARY KEY REFERENCES public.import_batches(batch_id),
 raw_file bytea NOT NULL CHECK(octet_length(raw_file) BETWEEN 1 AND 2000000),
 snapshot jsonb NOT NULL, revision integer NOT NULL CHECK(revision>0),
 reviewer text, approved_snapshot jsonb, last_comment text NOT NULL DEFAULT ''
);
CREATE TABLE oneledger_import_private.events (
 batch_id integer NOT NULL REFERENCES oneledger_import_private.stages(batch_id),
 revision integer NOT NULL, actor text NOT NULL, action text NOT NULL, comment text NOT NULL DEFAULT '',
 snapshot jsonb NOT NULL, occurred_at timestamptz NOT NULL DEFAULT statement_timestamp(),
 PRIMARY KEY(batch_id,revision)
);
CREATE TABLE oneledger_import_private.claims (
 entity text NOT NULL REFERENCES public.subsidiaries(subsidiary_id),
 transaction_id text NOT NULL, batch_id integer NOT NULL REFERENCES oneledger_import_private.stages(batch_id),
 PRIMARY KEY(entity,transaction_id)
);
ALTER TABLE oneledger_import_private.stages ENABLE ROW LEVEL SECURITY;
ALTER TABLE oneledger_import_private.events ENABLE ROW LEVEL SECURITY;
ALTER TABLE oneledger_import_private.claims ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON ALL TABLES IN SCHEMA oneledger_import_private FROM PUBLIC,anon,authenticated,service_role,oneledger_api,oneledger_fastapi;

-- Current mapping/partner validation; no reliance on the client or on stale preview.
CREATE FUNCTION oneledger_import_private.validate_snapshot(p_entity text,p_month text,p_tier integer,p_snapshot jsonb)
RETURNS void LANGUAGE plpgsql SET search_path=pg_catalog AS $$
DECLARE r jsonb; raw jsonb; v_mapping record; cp text; resolved text; dr numeric; cr numeric; tx text; source_no integer; expected_flag boolean;
BEGIN
 IF p_snapshot->>'entity' IS DISTINCT FROM p_entity OR p_snapshot->>'posting_month' IS DISTINCT FROM p_month
  OR p_snapshot->>'erp_tier' IS DISTINCT FROM p_tier::text
  OR p_snapshot->'validation_passed' IS DISTINCT FROM 'true'::jsonb
  OR p_snapshot->'issues' IS DISTINCT FROM '[]'::jsonb
  OR jsonb_typeof(p_snapshot->'rows') IS DISTINCT FROM 'array' OR jsonb_array_length(p_snapshot->'rows') NOT BETWEEN 2 AND 5000 THEN
  RAISE EXCEPTION 'Import has unresolved validation issues' USING ERRCODE='22023';
 END IF;
 IF p_month !~ '^[0-9]{4}-(0[1-9]|1[0-2])$' OR left(p_month,4)='0000' THEN RAISE EXCEPTION 'Invalid period' USING ERRCODE='22023'; END IF;
 LOCK TABLE public.period_locks IN SHARE MODE;
 IF EXISTS(SELECT 1 FROM public.period_locks WHERE posting_month=p_month) THEN RAISE EXCEPTION 'Period locked' USING ERRCODE='OL423'; END IF;
 FOR r IN SELECT value FROM jsonb_array_elements(p_snapshot->'rows') LOOP
  raw:=r->'raw'; tx:=raw->>'transaction_id'; source_no:=(r->>'source_line')::integer;
  IF tx IS NULL OR length(tx) NOT BETWEEN 1 AND 128 OR btrim(tx)<>tx OR tx ~ '^J-[0-9]+-[0-9]+$' OR source_no IS NULL OR source_no<2
   OR COALESCE(raw->>'subsidiary_id',p_entity)<>p_entity
   OR raw->>'transaction_date' IS NULL OR raw->>'transaction_date' !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$'
   OR left(raw->>'transaction_date',7)<>p_month
   OR to_char((raw->>'transaction_date')::date,'YYYY-MM-DD')<>raw->>'transaction_date'
   OR length(COALESCE(raw->>'notes',''))>2000
   OR COALESCE(raw->>'intercompany_flag','0') NOT IN ('0','1')
   OR raw->>'debit_amount' IS NULL OR raw->>'credit_amount' IS NULL
   OR raw->>'debit_amount' !~ '^(|(?:0|[1-9][0-9]{0,11})([.][0-9]{1,2})?)
   OR raw->>'credit_amount' !~ '^(|0|[1-9][0-9]{0,11})([.][0-9]{1,2})?$' THEN
    RAISE EXCEPTION 'Invalid import row' USING ERRCODE='22023';
  END IF;
  dr:=COALESCE(NULLIF(raw->>'debit_amount',''),'0')::numeric; cr:=COALESCE(NULLIF(raw->>'credit_amount',''),'0')::numeric;
  IF (dr>0)=(cr>0) OR dr*100 IS DISTINCT FROM (r->>'debit_minor')::numeric OR cr*100 IS DISTINCT FROM (r->>'credit_minor')::numeric THEN
    RAISE EXCEPTION 'Invalid import amount' USING ERRCODE='22023';
  END IF;
  SELECT m.corporate_code,m.revision,a.phase5_intercompany INTO v_mapping FROM public.tier_account_mappings m
   JOIN public.corporate_accounts a ON a.account_code=m.corporate_code
   WHERE m.tier=p_tier AND m.source_code=raw->>'account_code' AND m.revision>0
    AND m.approved_by IS NOT NULL AND m.approved_at IS NOT NULL AND a.active=1 FOR SHARE OF m,a;
  IF NOT FOUND OR v_mapping.corporate_code IS DISTINCT FROM r->>'corporate_code' OR v_mapping.revision IS DISTINCT FROM (r->>'mapping_revision')::bigint THEN
   RAISE EXCEPTION 'Mapping changed' USING ERRCODE='OL409';
  END IF;
  cp:=upper(btrim(COALESCE(raw->>'counterparty_id','')));
  expected_flag:=v_mapping.phase5_intercompany OR COALESCE(raw->>'intercompany_flag','0')='1' OR cp<>'';
  resolved:=NULL;
  IF expected_flag THEN
   SELECT s.subsidiary_id INTO resolved FROM public.subsidiaries s
   WHERE s.subsidiary_id<>p_entity AND s.subsidiary_id ~ '^(992580|5090(0[1-9]|[1-4][0-9]|50))$'
   AND (cp=s.subsidiary_id OR cp=oneledger_draft_private.partner_code(s.subsidiary_id) OR EXISTS(
    SELECT 1 FROM oneledger_draft_private.partner_aliases pa WHERE pa.origin_entity=p_entity AND pa.alias_code=cp AND pa.partner_entity=s.subsidiary_id))
   FOR SHARE;
   IF NOT FOUND THEN RAISE EXCEPTION 'Partner required' USING ERRCODE='OL422'; END IF;
  END IF;
  IF resolved IS DISTINCT FROM r->>'resolved_counterparty' OR expected_flag IS DISTINCT FROM (r->>'intercompany')::boolean THEN
   RAISE EXCEPTION 'Partner mapping changed' USING ERRCODE='OL409';
  END IF;
 END LOOP;
 IF EXISTS(SELECT 1 FROM jsonb_array_elements(p_snapshot->'rows') x GROUP BY x->>'source_line' HAVING count(*)>1)
 OR EXISTS(SELECT 1 FROM jsonb_array_elements(p_snapshot->'rows') x GROUP BY x->'raw'->>'transaction_id'
   HAVING count(*)<2 OR sum((x->>'debit_minor')::numeric)<>sum((x->>'credit_minor')::numeric)
    OR count(DISTINCT x->>'resolved_counterparty')>1)
 OR (SELECT sum((x->>'debit_minor')::numeric) FROM jsonb_array_elements(p_snapshot->'rows') x)>99999999999999
 OR (SELECT sum((x->>'debit_minor')::numeric) FROM jsonb_array_elements(p_snapshot->'rows') x) IS DISTINCT FROM (p_snapshot->>'total_debit_minor')::numeric
 OR (SELECT sum((x->>'credit_minor')::numeric) FROM jsonb_array_elements(p_snapshot->'rows') x) IS DISTINCT FROM (p_snapshot->>'total_credit_minor')::numeric THEN
  RAISE EXCEPTION 'Import totals or transaction grouping invalid' USING ERRCODE='22023';
 END IF;
END $$;

CREATE FUNCTION oneledger_import_private.stage(p_actor text,p_entity text,p_month text,p_filename text,p_raw bytea,p_snapshot jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE v_tier integer; v_hash text; v_batch integer; b public.import_batches%ROWTYPE; s oneledger_import_private.stages%ROWTYPE; v_status text; v_rev integer; v_now text:=statement_timestamp()::text;
BEGIN
 PERFORM 1 FROM oneledger_draft_private.scope(p_actor,p_entity,true);
 SELECT erp_tier INTO v_tier FROM public.subsidiaries WHERE subsidiary_id=p_entity FOR SHARE;
 IF p_entity='992580' OR v_tier IS NULL OR v_tier NOT BETWEEN 1 AND 4 OR p_filename IS NULL OR length(p_filename) NOT BETWEEN 1 AND 255
 OR p_raw IS NULL OR octet_length(p_raw) NOT BETWEEN 1 AND 2000000 OR p_month IS NULL OR p_month !~ '^[0-9]{4}-(0[1-9]|1[0-2])$' OR left(p_month,4)='0000' THEN
  RAISE EXCEPTION 'Invalid import' USING ERRCODE='22023';
 END IF;
 v_hash:=encode(sha256(p_raw),'hex');
 IF p_snapshot->>'file_sha256' IS DISTINCT FROM v_hash OR p_snapshot->>'entity' IS DISTINCT FROM p_entity
 OR p_snapshot->>'posting_month' IS DISTINCT FROM p_month OR p_snapshot->>'erp_tier' IS DISTINCT FROM v_tier::text
 OR jsonb_typeof(p_snapshot->'rows') IS DISTINCT FROM 'array' OR jsonb_array_length(p_snapshot->'rows') NOT BETWEEN 1 AND 5000 THEN
  RAISE EXCEPTION 'Invalid staged snapshot' USING ERRCODE='22023';
 END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended('import:'||p_entity,509009));
 SELECT * INTO b FROM public.import_batches WHERE subsidiary_id=p_entity AND file_sha256=v_hash FOR UPDATE;
 IF FOUND THEN
  SELECT * INTO s FROM oneledger_import_private.stages WHERE batch_id=b.batch_id FOR UPDATE;
  IF NOT FOUND OR b.uploaded_by<>p_actor OR b.posting_month<>p_month THEN RAISE EXCEPTION 'File already exists' USING ERRCODE='OL409'; END IF;
  IF b.status NOT IN ('draft','blocked','rejected') THEN RETURN jsonb_build_object('batch_id',b.batch_id,'revision',s.revision,'status',b.status,'replayed',true); END IF;
  IF s.snapshot=p_snapshot AND b.status<>'rejected' THEN RETURN jsonb_build_object('batch_id',b.batch_id,'revision',s.revision,'status',b.status,'replayed',true); END IF;
  v_batch:=b.batch_id; v_rev:=s.revision+1;
 ELSE
  v_rev:=1;
  INSERT INTO public.import_batches(subsidiary_id,erp_tier,filename,file_sha256,uploaded_by,uploaded_at,status,line_count,total_debits,total_credits,posting_month,description,modified_by,modified_at)
  VALUES(p_entity,v_tier,p_filename,v_hash,p_actor,v_now,'draft',jsonb_array_length(p_snapshot->'rows'),'0','0',p_month,'OneLedger CSV import',p_actor,v_now)
  RETURNING batch_id INTO v_batch;
 END IF;
 v_status:=CASE WHEN p_snapshot->'validation_passed'='true'::jsonb THEN 'draft' ELSE 'blocked' END;
 INSERT INTO oneledger_import_private.stages(batch_id,raw_file,snapshot,revision) VALUES(v_batch,p_raw,p_snapshot,v_rev)
 ON CONFLICT(batch_id) DO UPDATE SET snapshot=EXCLUDED.snapshot,revision=EXCLUDED.revision,reviewer=NULL,approved_snapshot=NULL,last_comment='';
 UPDATE public.import_batches SET status=v_status,erp_tier=v_tier,line_count=jsonb_array_length(p_snapshot->'rows'),total_debits=((p_snapshot->>'total_debit_minor')::numeric/100)::text,
 total_credits=((p_snapshot->>'total_credit_minor')::numeric/100)::text,modified_by=p_actor,modified_at=v_now WHERE batch_id=v_batch;
 INSERT INTO oneledger_import_private.events(batch_id,revision,actor,action,snapshot) VALUES(v_batch,v_rev,p_actor,'stage',p_snapshot);
 RETURN jsonb_build_object('batch_id',v_batch,'revision',v_rev,'status',v_status);
END $$;

CREATE FUNCTION oneledger_import_private.read_batches(p_actor text,p_entity text,p_batch integer)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE v_mode text; result jsonb;
BEGIN
 SELECT account_mode INTO v_mode FROM oneledger_draft_private.scope(p_actor,p_entity,false);
 SELECT COALESCE(jsonb_agg(z.item ORDER BY z.batch_id DESC),'[]'::jsonb) INTO result FROM (
 SELECT b.batch_id,jsonb_build_object('batch_id',b.batch_id,'filename',b.filename,'entity',b.subsidiary_id,'period',b.posting_month,
 'status',b.status,'revision',s.revision,'uploader',b.uploaded_by,'reviewer',s.reviewer,'comment',s.last_comment,
 'line_count',b.line_count,'total_debits',b.total_debits,'total_credits',b.total_credits,
 'requires_review',s.snapshot->'requires_review','own',b.uploaded_by=p_actor,
 'corporate',v_mode='corporate',
 'issue_count',jsonb_array_length(s.snapshot->'issues')) || CASE WHEN p_batch IS NULL THEN '{}'::jsonb ELSE jsonb_build_object('issues',s.snapshot->'issues','rows',
 (SELECT COALESCE(jsonb_agg(CASE WHEN v_mode='corporate' THEN x ELSE x-'corporate_code'-'mapping_revision' END ORDER BY (x->>'source_line')::integer),'[]'::jsonb)
 FROM jsonb_array_elements(s.snapshot->'rows') x),
 'history',(SELECT COALESCE(jsonb_agg(jsonb_build_object('action',e.action,'actor',e.actor,'at',e.occurred_at,'comment',e.comment) ORDER BY e.revision),'[]'::jsonb)
 FROM oneledger_import_private.events e WHERE e.batch_id=b.batch_id)) END AS item
 FROM public.import_batches b JOIN oneledger_import_private.stages s USING(batch_id)
 WHERE b.subsidiary_id=p_entity AND (b.uploaded_by=p_actor OR v_mode='corporate')
 AND (p_batch IS NULL OR b.batch_id=p_batch) ORDER BY CASE WHEN b.status IN ('blocked','pending_review','approved') THEN 0 ELSE 1 END,b.batch_id DESC LIMIT 100) z;
 RETURN result;
END $$;

CREATE FUNCTION oneledger_import_private.act(p_actor text,p_entity text,p_batch integer,p_revision integer,p_action text,p_comment text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE b public.import_batches%ROWTYPE; s oneledger_import_private.stages%ROWTYPE; v_mode text; v_tier integer; v_status text; v_rev integer;
 v_review boolean; r jsonb; raw jsonb; v_line integer; v_record integer; v_now text:=statement_timestamp()::text;
BEGIN
 SELECT account_mode INTO v_mode FROM oneledger_draft_private.scope(p_actor,p_entity,true);
 SELECT erp_tier INTO v_tier FROM public.subsidiaries WHERE subsidiary_id=p_entity FOR SHARE;
 PERFORM pg_advisory_xact_lock(hashtextextended('import:'||p_entity,509009));
 SELECT * INTO b FROM public.import_batches WHERE batch_id=p_batch AND subsidiary_id=p_entity FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Import not accessible' USING ERRCODE='42501'; END IF;
 SELECT * INTO s FROM oneledger_import_private.stages WHERE batch_id=p_batch FOR UPDATE;
 IF NOT FOUND OR (b.uploaded_by<>p_actor AND v_mode<>'corporate') THEN RAISE EXCEPTION 'Import not accessible' USING ERRCODE='42501'; END IF;
 IF p_action IS NULL OR p_action NOT IN ('request_post','approve','reject','post') OR p_revision IS NULL OR p_comment IS NULL OR length(p_comment)>2000 THEN
  RAISE EXCEPTION 'Invalid import action' USING ERRCODE='22023'; END IF;
 IF b.status='posted' AND b.posted_by=p_actor AND p_revision=s.revision-1 AND p_action IN ('post','request_post') THEN
  RETURN jsonb_build_object('batch_id',p_batch,'revision',s.revision,'status','posted','replayed',true); END IF;
 IF p_revision<>s.revision THEN RAISE EXCEPTION 'Import changed' USING ERRCODE='OL409'; END IF;
 v_rev:=s.revision+1;
 v_review:=EXISTS(SELECT 1 FROM jsonb_array_elements(s.snapshot->'rows') x WHERE x->'intercompany'='true'::jsonb);
 IF p_action='request_post' THEN
  IF b.uploaded_by<>p_actor OR b.status<>'draft' THEN RAISE EXCEPTION 'Owned valid draft required' USING ERRCODE='42501'; END IF;
  PERFORM oneledger_import_private.validate_snapshot(p_entity,b.posting_month,v_tier,s.snapshot);
  v_status:=CASE WHEN v_review THEN 'pending_review' ELSE 'posted' END;
 ELSIF p_action IN ('approve','reject') THEN
  IF v_mode<>'corporate' OR b.uploaded_by=p_actor OR b.status<>'pending_review' OR p_comment !~ '[^[:space:]]' THEN
   RAISE EXCEPTION 'Independent reviewer required' USING ERRCODE='42501'; END IF;
  IF p_action='approve' THEN
   PERFORM oneledger_import_private.validate_snapshot(p_entity,b.posting_month,v_tier,s.snapshot);
   v_status:='approved';
   UPDATE oneledger_import_private.stages SET reviewer=p_actor,approved_snapshot=s.snapshot WHERE batch_id=p_batch;
  ELSE v_status:='rejected'; END IF;
 ELSE
  IF v_mode<>'corporate' OR b.uploaded_by=p_actor OR b.status<>'approved' OR s.reviewer IS DISTINCT FROM p_actor OR s.approved_snapshot IS DISTINCT FROM s.snapshot THEN
   RAISE EXCEPTION 'Independent current approval required' USING ERRCODE='42501'; END IF;
  PERFORM oneledger_import_private.validate_snapshot(p_entity,b.posting_month,v_tier,s.snapshot);
  v_status:='posted';
 END IF;
 IF v_status IN ('pending_review','approved','posted') THEN
  IF EXISTS(SELECT 1 FROM jsonb_array_elements(s.snapshot->'rows') x JOIN public.transactions t
    ON t.subsidiary_id=p_entity AND t.transaction_id=x->'raw'->>'transaction_id')
   OR EXISTS(SELECT 1 FROM jsonb_array_elements(s.snapshot->'rows') x JOIN oneledger_import_private.claims c
    ON c.entity=p_entity AND c.transaction_id=x->'raw'->>'transaction_id') THEN
   RAISE EXCEPTION 'Duplicate or overlapping source transaction' USING ERRCODE='OL409';
  END IF;
 END IF;
 IF v_status='posted' THEN
  INSERT INTO oneledger_import_private.claims(entity,transaction_id,batch_id)
  SELECT DISTINCT p_entity,x->'raw'->>'transaction_id',p_batch FROM jsonb_array_elements(s.snapshot->'rows') x;
  FOR r IN SELECT value FROM jsonb_array_elements(s.snapshot->'rows') LOOP
   raw:=r->'raw';
   INSERT INTO public.import_lines(batch_id,source_line,transaction_id,source_account_code,account_code,debit_amount,credit_amount,transaction_date,user_id,intercompany_flag,notes)
   VALUES(p_batch,(r->>'source_line')::integer,raw->>'transaction_id',raw->>'account_code',r->>'corporate_code',raw->>'debit_amount',raw->>'credit_amount',raw->>'transaction_date',b.uploaded_by,
    CASE WHEN r->'intercompany'='true'::jsonb THEN 1 ELSE 0 END,COALESCE(raw->>'notes','')) RETURNING line_id INTO v_line;
   INSERT INTO public.transactions(subsidiary_id,transaction_id,account_code,debit_amount,credit_amount,transaction_date,user_id,intercompany_flag,batch_origin,batch_number,notes,posting_month,source_account_code,posted_by,posted_at,phase5_mapping_revision,phase5_counterparty)
   VALUES(p_entity,raw->>'transaction_id',r->>'corporate_code',(r->>'debit_minor')::numeric/100,(r->>'credit_minor')::numeric/100,raw->>'transaction_date',b.uploaded_by,
    CASE WHEN r->'intercompany'='true'::jsonb THEN 1 ELSE 0 END,'import',p_batch,COALESCE(raw->>'notes',''),b.posting_month,raw->>'account_code',p_actor,v_now,(r->>'mapping_revision')::bigint,r->>'resolved_counterparty')
   RETURNING record_id INTO v_record;
   INSERT INTO public.ledger_links(source_type,source_batch_id,line_id,transaction_record_id) VALUES('import',p_batch,v_line,v_record);
  END LOOP;
 END IF;
 UPDATE public.import_batches SET status=v_status,modified_by=p_actor,modified_at=v_now,
 posted_by=CASE WHEN v_status='posted' THEN p_actor ELSE posted_by END,posted_at=CASE WHEN v_status='posted' THEN v_now ELSE posted_at END WHERE batch_id=p_batch;
 UPDATE oneledger_import_private.stages SET revision=v_rev,last_comment=p_comment WHERE batch_id=p_batch;
 INSERT INTO oneledger_import_private.events(batch_id,revision,actor,action,comment,snapshot) VALUES(p_batch,v_rev,p_actor,p_action,p_comment,s.snapshot);
 RETURN jsonb_build_object('batch_id',p_batch,'revision',v_rev,'status',v_status);
END $$;

REVOKE ALL ON ALL FUNCTIONS IN SCHEMA oneledger_import_private FROM PUBLIC,anon,authenticated,service_role,oneledger_api,oneledger_fastapi;
GRANT USAGE ON SCHEMA oneledger_import_private TO oneledger_api;
GRANT EXECUTE ON FUNCTION oneledger_import_private.stage(text,text,text,text,bytea,jsonb),oneledger_import_private.read_batches(text,text,integer),oneledger_import_private.act(text,text,integer,integer,text,text) TO oneledger_api;
COMMIT;

   OR raw->>'credit_amount' !~ '^(|(?:0|[1-9][0-9]{0,11})([.][0-9]{1,2})?) THEN
    RAISE EXCEPTION 'Invalid import row' USING ERRCODE='22023';
  END IF;
  dr:=COALESCE(NULLIF(raw->>'debit_amount',''),'0')::numeric; cr:=COALESCE(NULLIF(raw->>'credit_amount',''),'0')::numeric;
  IF (dr>0)=(cr>0) OR dr*100 IS DISTINCT FROM (r->>'debit_minor')::numeric OR cr*100 IS DISTINCT FROM (r->>'credit_minor')::numeric THEN
    RAISE EXCEPTION 'Invalid import amount' USING ERRCODE='22023';
  END IF;
  SELECT m.corporate_code,m.revision,a.phase5_intercompany INTO v_mapping FROM public.tier_account_mappings m
   JOIN public.corporate_accounts a ON a.account_code=m.corporate_code
   WHERE m.tier=p_tier AND m.source_code=raw->>'account_code' AND m.revision>0
    AND m.approved_by IS NOT NULL AND m.approved_at IS NOT NULL AND a.active=1 FOR SHARE OF m,a;
  IF NOT FOUND OR v_mapping.corporate_code IS DISTINCT FROM r->>'corporate_code' OR v_mapping.revision IS DISTINCT FROM (r->>'mapping_revision')::bigint THEN
   RAISE EXCEPTION 'Mapping changed' USING ERRCODE='OL409';
  END IF;
  cp:=upper(btrim(COALESCE(raw->>'counterparty_id','')));
  expected_flag:=v_mapping.phase5_intercompany OR COALESCE(raw->>'intercompany_flag','0')='1' OR cp<>'';
  resolved:=NULL;
  IF expected_flag THEN
   SELECT s.subsidiary_id INTO resolved FROM public.subsidiaries s
   WHERE s.subsidiary_id<>p_entity AND s.subsidiary_id ~ '^(992580|5090(0[1-9]|[1-4][0-9]|50))$'
   AND (cp=s.subsidiary_id OR cp=oneledger_draft_private.partner_code(s.subsidiary_id) OR EXISTS(
    SELECT 1 FROM oneledger_draft_private.partner_aliases pa WHERE pa.origin_entity=p_entity AND pa.alias_code=cp AND pa.partner_entity=s.subsidiary_id))
   FOR SHARE;
   IF NOT FOUND THEN RAISE EXCEPTION 'Partner required' USING ERRCODE='OL422'; END IF;
  END IF;
  IF resolved IS DISTINCT FROM r->>'resolved_counterparty' OR expected_flag IS DISTINCT FROM (r->>'intercompany')::boolean THEN
   RAISE EXCEPTION 'Partner mapping changed' USING ERRCODE='OL409';
  END IF;
 END LOOP;
 IF EXISTS(SELECT 1 FROM jsonb_array_elements(p_snapshot->'rows') x GROUP BY x->>'source_line' HAVING count(*)>1)
 OR EXISTS(SELECT 1 FROM jsonb_array_elements(p_snapshot->'rows') x GROUP BY x->'raw'->>'transaction_id'
   HAVING count(*)<2 OR sum((x->>'debit_minor')::numeric)<>sum((x->>'credit_minor')::numeric)
    OR count(DISTINCT x->>'resolved_counterparty')>1)
 OR (SELECT sum((x->>'debit_minor')::numeric) FROM jsonb_array_elements(p_snapshot->'rows') x)>99999999999999
 OR (SELECT sum((x->>'debit_minor')::numeric) FROM jsonb_array_elements(p_snapshot->'rows') x) IS DISTINCT FROM (p_snapshot->>'total_debit_minor')::numeric
 OR (SELECT sum((x->>'credit_minor')::numeric) FROM jsonb_array_elements(p_snapshot->'rows') x) IS DISTINCT FROM (p_snapshot->>'total_credit_minor')::numeric THEN
  RAISE EXCEPTION 'Import totals or transaction grouping invalid' USING ERRCODE='22023';
 END IF;
END $$;

CREATE FUNCTION oneledger_import_private.stage(p_actor text,p_entity text,p_month text,p_filename text,p_raw bytea,p_snapshot jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE v_tier integer; v_hash text; v_batch integer; b public.import_batches%ROWTYPE; s oneledger_import_private.stages%ROWTYPE; v_status text; v_rev integer; v_now text:=statement_timestamp()::text;
BEGIN
 PERFORM 1 FROM oneledger_draft_private.scope(p_actor,p_entity,true);
 SELECT erp_tier INTO v_tier FROM public.subsidiaries WHERE subsidiary_id=p_entity FOR SHARE;
 IF p_entity='992580' OR v_tier IS NULL OR v_tier NOT BETWEEN 1 AND 4 OR p_filename IS NULL OR length(p_filename) NOT BETWEEN 1 AND 255
 OR p_raw IS NULL OR octet_length(p_raw) NOT BETWEEN 1 AND 2000000 OR p_month IS NULL OR p_month !~ '^[0-9]{4}-(0[1-9]|1[0-2])$' OR left(p_month,4)='0000' THEN
  RAISE EXCEPTION 'Invalid import' USING ERRCODE='22023';
 END IF;
 v_hash:=encode(sha256(p_raw),'hex');
 IF p_snapshot->>'file_sha256' IS DISTINCT FROM v_hash OR p_snapshot->>'entity' IS DISTINCT FROM p_entity
 OR p_snapshot->>'posting_month' IS DISTINCT FROM p_month OR p_snapshot->>'erp_tier' IS DISTINCT FROM v_tier::text
 OR jsonb_typeof(p_snapshot->'rows') IS DISTINCT FROM 'array' OR jsonb_array_length(p_snapshot->'rows') NOT BETWEEN 1 AND 5000 THEN
  RAISE EXCEPTION 'Invalid staged snapshot' USING ERRCODE='22023';
 END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended('import:'||p_entity,509009));
 SELECT * INTO b FROM public.import_batches WHERE subsidiary_id=p_entity AND file_sha256=v_hash FOR UPDATE;
 IF FOUND THEN
  SELECT * INTO s FROM oneledger_import_private.stages WHERE batch_id=b.batch_id FOR UPDATE;
  IF NOT FOUND OR b.uploaded_by<>p_actor OR b.posting_month<>p_month THEN RAISE EXCEPTION 'File already exists' USING ERRCODE='OL409'; END IF;
  IF b.status NOT IN ('draft','blocked','rejected') THEN RETURN jsonb_build_object('batch_id',b.batch_id,'revision',s.revision,'status',b.status,'replayed',true); END IF;
  IF s.snapshot=p_snapshot AND b.status<>'rejected' THEN RETURN jsonb_build_object('batch_id',b.batch_id,'revision',s.revision,'status',b.status,'replayed',true); END IF;
  v_batch:=b.batch_id; v_rev:=s.revision+1;
 ELSE
  v_rev:=1;
  INSERT INTO public.import_batches(subsidiary_id,erp_tier,filename,file_sha256,uploaded_by,uploaded_at,status,line_count,total_debits,total_credits,posting_month,description,modified_by,modified_at)
  VALUES(p_entity,v_tier,p_filename,v_hash,p_actor,v_now,'draft',jsonb_array_length(p_snapshot->'rows'),'0','0',p_month,'OneLedger CSV import',p_actor,v_now)
  RETURNING batch_id INTO v_batch;
 END IF;
 v_status:=CASE WHEN p_snapshot->'validation_passed'='true'::jsonb THEN 'draft' ELSE 'blocked' END;
 INSERT INTO oneledger_import_private.stages(batch_id,raw_file,snapshot,revision) VALUES(v_batch,p_raw,p_snapshot,v_rev)
 ON CONFLICT(batch_id) DO UPDATE SET snapshot=EXCLUDED.snapshot,revision=EXCLUDED.revision,reviewer=NULL,approved_snapshot=NULL,last_comment='';
 UPDATE public.import_batches SET status=v_status,erp_tier=v_tier,line_count=jsonb_array_length(p_snapshot->'rows'),total_debits=((p_snapshot->>'total_debit_minor')::numeric/100)::text,
 total_credits=((p_snapshot->>'total_credit_minor')::numeric/100)::text,modified_by=p_actor,modified_at=v_now WHERE batch_id=v_batch;
 INSERT INTO oneledger_import_private.events(batch_id,revision,actor,action,snapshot) VALUES(v_batch,v_rev,p_actor,'stage',p_snapshot);
 RETURN jsonb_build_object('batch_id',v_batch,'revision',v_rev,'status',v_status);
END $$;

CREATE FUNCTION oneledger_import_private.read_batches(p_actor text,p_entity text,p_batch integer)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE v_mode text; result jsonb;
BEGIN
 SELECT account_mode INTO v_mode FROM oneledger_draft_private.scope(p_actor,p_entity,false);
 SELECT COALESCE(jsonb_agg(z.item ORDER BY z.batch_id DESC),'[]'::jsonb) INTO result FROM (
 SELECT b.batch_id,jsonb_build_object('batch_id',b.batch_id,'filename',b.filename,'entity',b.subsidiary_id,'period',b.posting_month,
 'status',b.status,'revision',s.revision,'uploader',b.uploaded_by,'reviewer',s.reviewer,'comment',s.last_comment,
 'line_count',b.line_count,'total_debits',b.total_debits,'total_credits',b.total_credits,
 'requires_review',s.snapshot->'requires_review','own',b.uploaded_by=p_actor,
 'corporate',v_mode='corporate',
 'issue_count',jsonb_array_length(s.snapshot->'issues')) || CASE WHEN p_batch IS NULL THEN '{}'::jsonb ELSE jsonb_build_object('issues',s.snapshot->'issues','rows',
 (SELECT COALESCE(jsonb_agg(CASE WHEN v_mode='corporate' THEN x ELSE x-'corporate_code'-'mapping_revision' END ORDER BY (x->>'source_line')::integer),'[]'::jsonb)
 FROM jsonb_array_elements(s.snapshot->'rows') x),
 'history',(SELECT COALESCE(jsonb_agg(jsonb_build_object('action',e.action,'actor',e.actor,'at',e.occurred_at,'comment',e.comment) ORDER BY e.revision),'[]'::jsonb)
 FROM oneledger_import_private.events e WHERE e.batch_id=b.batch_id)) END AS item
 FROM public.import_batches b JOIN oneledger_import_private.stages s USING(batch_id)
 WHERE b.subsidiary_id=p_entity AND (b.uploaded_by=p_actor OR v_mode='corporate')
 AND (p_batch IS NULL OR b.batch_id=p_batch) ORDER BY CASE WHEN b.status IN ('blocked','pending_review','approved') THEN 0 ELSE 1 END,b.batch_id DESC LIMIT 100) z;
 RETURN result;
END $$;

CREATE FUNCTION oneledger_import_private.act(p_actor text,p_entity text,p_batch integer,p_revision integer,p_action text,p_comment text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE b public.import_batches%ROWTYPE; s oneledger_import_private.stages%ROWTYPE; v_mode text; v_tier integer; v_status text; v_rev integer;
 v_review boolean; r jsonb; raw jsonb; v_line integer; v_record integer; v_now text:=statement_timestamp()::text;
BEGIN
 SELECT account_mode INTO v_mode FROM oneledger_draft_private.scope(p_actor,p_entity,true);
 SELECT erp_tier INTO v_tier FROM public.subsidiaries WHERE subsidiary_id=p_entity FOR SHARE;
 PERFORM pg_advisory_xact_lock(hashtextextended('import:'||p_entity,509009));
 SELECT * INTO b FROM public.import_batches WHERE batch_id=p_batch AND subsidiary_id=p_entity FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Import not accessible' USING ERRCODE='42501'; END IF;
 SELECT * INTO s FROM oneledger_import_private.stages WHERE batch_id=p_batch FOR UPDATE;
 IF NOT FOUND OR (b.uploaded_by<>p_actor AND v_mode<>'corporate') THEN RAISE EXCEPTION 'Import not accessible' USING ERRCODE='42501'; END IF;
 IF p_action IS NULL OR p_action NOT IN ('request_post','approve','reject','post') OR p_revision IS NULL OR p_comment IS NULL OR length(p_comment)>2000 THEN
  RAISE EXCEPTION 'Invalid import action' USING ERRCODE='22023'; END IF;
 IF b.status='posted' AND b.posted_by=p_actor AND p_revision=s.revision-1 AND p_action IN ('post','request_post') THEN
  RETURN jsonb_build_object('batch_id',p_batch,'revision',s.revision,'status','posted','replayed',true); END IF;
 IF p_revision<>s.revision THEN RAISE EXCEPTION 'Import changed' USING ERRCODE='OL409'; END IF;
 v_rev:=s.revision+1;
 v_review:=EXISTS(SELECT 1 FROM jsonb_array_elements(s.snapshot->'rows') x WHERE x->'intercompany'='true'::jsonb);
 IF p_action='request_post' THEN
  IF b.uploaded_by<>p_actor OR b.status<>'draft' THEN RAISE EXCEPTION 'Owned valid draft required' USING ERRCODE='42501'; END IF;
  PERFORM oneledger_import_private.validate_snapshot(p_entity,b.posting_month,v_tier,s.snapshot);
  v_status:=CASE WHEN v_review THEN 'pending_review' ELSE 'posted' END;
 ELSIF p_action IN ('approve','reject') THEN
  IF v_mode<>'corporate' OR b.uploaded_by=p_actor OR b.status<>'pending_review' OR p_comment !~ '[^[:space:]]' THEN
   RAISE EXCEPTION 'Independent reviewer required' USING ERRCODE='42501'; END IF;
  IF p_action='approve' THEN
   PERFORM oneledger_import_private.validate_snapshot(p_entity,b.posting_month,v_tier,s.snapshot);
   v_status:='approved';
   UPDATE oneledger_import_private.stages SET reviewer=p_actor,approved_snapshot=s.snapshot WHERE batch_id=p_batch;
  ELSE v_status:='rejected'; END IF;
 ELSE
  IF v_mode<>'corporate' OR b.uploaded_by=p_actor OR b.status<>'approved' OR s.reviewer IS DISTINCT FROM p_actor OR s.approved_snapshot IS DISTINCT FROM s.snapshot THEN
   RAISE EXCEPTION 'Independent current approval required' USING ERRCODE='42501'; END IF;
  PERFORM oneledger_import_private.validate_snapshot(p_entity,b.posting_month,v_tier,s.snapshot);
  v_status:='posted';
 END IF;
 IF v_status IN ('pending_review','approved','posted') THEN
  IF EXISTS(SELECT 1 FROM jsonb_array_elements(s.snapshot->'rows') x JOIN public.transactions t
    ON t.subsidiary_id=p_entity AND t.transaction_id=x->'raw'->>'transaction_id')
   OR EXISTS(SELECT 1 FROM jsonb_array_elements(s.snapshot->'rows') x JOIN oneledger_import_private.claims c
    ON c.entity=p_entity AND c.transaction_id=x->'raw'->>'transaction_id') THEN
   RAISE EXCEPTION 'Duplicate or overlapping source transaction' USING ERRCODE='OL409';
  END IF;
 END IF;
 IF v_status='posted' THEN
  INSERT INTO oneledger_import_private.claims(entity,transaction_id,batch_id)
  SELECT DISTINCT p_entity,x->'raw'->>'transaction_id',p_batch FROM jsonb_array_elements(s.snapshot->'rows') x;
  FOR r IN SELECT value FROM jsonb_array_elements(s.snapshot->'rows') LOOP
   raw:=r->'raw';
   INSERT INTO public.import_lines(batch_id,source_line,transaction_id,source_account_code,account_code,debit_amount,credit_amount,transaction_date,user_id,intercompany_flag,notes)
   VALUES(p_batch,(r->>'source_line')::integer,raw->>'transaction_id',raw->>'account_code',r->>'corporate_code',raw->>'debit_amount',raw->>'credit_amount',raw->>'transaction_date',b.uploaded_by,
    CASE WHEN r->'intercompany'='true'::jsonb THEN 1 ELSE 0 END,COALESCE(raw->>'notes','')) RETURNING line_id INTO v_line;
   INSERT INTO public.transactions(subsidiary_id,transaction_id,account_code,debit_amount,credit_amount,transaction_date,user_id,intercompany_flag,batch_origin,batch_number,notes,posting_month,source_account_code,posted_by,posted_at,phase5_mapping_revision,phase5_counterparty)
   VALUES(p_entity,raw->>'transaction_id',r->>'corporate_code',(r->>'debit_minor')::numeric/100,(r->>'credit_minor')::numeric/100,raw->>'transaction_date',b.uploaded_by,
    CASE WHEN r->'intercompany'='true'::jsonb THEN 1 ELSE 0 END,'import',p_batch,COALESCE(raw->>'notes',''),b.posting_month,raw->>'account_code',p_actor,v_now,(r->>'mapping_revision')::bigint,r->>'resolved_counterparty')
   RETURNING record_id INTO v_record;
   INSERT INTO public.ledger_links(source_type,source_batch_id,line_id,transaction_record_id) VALUES('import',p_batch,v_line,v_record);
  END LOOP;
 END IF;
 UPDATE public.import_batches SET status=v_status,modified_by=p_actor,modified_at=v_now,
 posted_by=CASE WHEN v_status='posted' THEN p_actor ELSE posted_by END,posted_at=CASE WHEN v_status='posted' THEN v_now ELSE posted_at END WHERE batch_id=p_batch;
 UPDATE oneledger_import_private.stages SET revision=v_rev,last_comment=p_comment WHERE batch_id=p_batch;
 INSERT INTO oneledger_import_private.events(batch_id,revision,actor,action,comment,snapshot) VALUES(p_batch,v_rev,p_actor,p_action,p_comment,s.snapshot);
 RETURN jsonb_build_object('batch_id',p_batch,'revision',v_rev,'status',v_status);
END $$;

REVOKE ALL ON ALL FUNCTIONS IN SCHEMA oneledger_import_private FROM PUBLIC,anon,authenticated,service_role,oneledger_api,oneledger_fastapi;
GRANT USAGE ON SCHEMA oneledger_import_private TO oneledger_api;
GRANT EXECUTE ON FUNCTION oneledger_import_private.stage(text,text,text,text,bytea,jsonb),oneledger_import_private.read_batches(text,text,integer),oneledger_import_private.act(text,text,integer,integer,text,text) TO oneledger_api;
COMMIT;
 THEN
    RAISE EXCEPTION 'Invalid import row' USING ERRCODE='22023';
  END IF;
  dr:=COALESCE(NULLIF(raw->>'debit_amount',''),'0')::numeric; cr:=COALESCE(NULLIF(raw->>'credit_amount',''),'0')::numeric;
  IF (dr>0)=(cr>0) OR dr*100 IS DISTINCT FROM (r->>'debit_minor')::numeric OR cr*100 IS DISTINCT FROM (r->>'credit_minor')::numeric THEN
    RAISE EXCEPTION 'Invalid import amount' USING ERRCODE='22023';
  END IF;
  SELECT m.corporate_code,m.revision,a.phase5_intercompany INTO v_mapping FROM public.tier_account_mappings m
   JOIN public.corporate_accounts a ON a.account_code=m.corporate_code
   WHERE m.tier=p_tier AND m.source_code=raw->>'account_code' AND m.revision>0
    AND m.approved_by IS NOT NULL AND m.approved_at IS NOT NULL AND a.active=1 FOR SHARE OF m,a;
  IF NOT FOUND OR v_mapping.corporate_code IS DISTINCT FROM r->>'corporate_code' OR v_mapping.revision IS DISTINCT FROM (r->>'mapping_revision')::bigint THEN
   RAISE EXCEPTION 'Mapping changed' USING ERRCODE='OL409';
  END IF;
  cp:=upper(btrim(COALESCE(raw->>'counterparty_id','')));
  expected_flag:=v_mapping.phase5_intercompany OR COALESCE(raw->>'intercompany_flag','0')='1' OR cp<>'';
  resolved:=NULL;
  IF expected_flag THEN
   SELECT s.subsidiary_id INTO resolved FROM public.subsidiaries s
   WHERE s.subsidiary_id<>p_entity AND s.subsidiary_id ~ '^(992580|5090(0[1-9]|[1-4][0-9]|50))$'
   AND (cp=s.subsidiary_id OR cp=oneledger_draft_private.partner_code(s.subsidiary_id) OR EXISTS(
    SELECT 1 FROM oneledger_draft_private.partner_aliases pa WHERE pa.origin_entity=p_entity AND pa.alias_code=cp AND pa.partner_entity=s.subsidiary_id))
   FOR SHARE;
   IF NOT FOUND THEN RAISE EXCEPTION 'Partner required' USING ERRCODE='OL422'; END IF;
  END IF;
  IF resolved IS DISTINCT FROM r->>'resolved_counterparty' OR expected_flag IS DISTINCT FROM (r->>'intercompany')::boolean THEN
   RAISE EXCEPTION 'Partner mapping changed' USING ERRCODE='OL409';
  END IF;
 END LOOP;
 IF EXISTS(SELECT 1 FROM jsonb_array_elements(p_snapshot->'rows') x GROUP BY x->>'source_line' HAVING count(*)>1)
 OR EXISTS(SELECT 1 FROM jsonb_array_elements(p_snapshot->'rows') x GROUP BY x->'raw'->>'transaction_id'
   HAVING count(*)<2 OR sum((x->>'debit_minor')::numeric)<>sum((x->>'credit_minor')::numeric)
    OR count(DISTINCT x->>'resolved_counterparty')>1)
 OR (SELECT sum((x->>'debit_minor')::numeric) FROM jsonb_array_elements(p_snapshot->'rows') x)>99999999999999
 OR (SELECT sum((x->>'debit_minor')::numeric) FROM jsonb_array_elements(p_snapshot->'rows') x) IS DISTINCT FROM (p_snapshot->>'total_debit_minor')::numeric
 OR (SELECT sum((x->>'credit_minor')::numeric) FROM jsonb_array_elements(p_snapshot->'rows') x) IS DISTINCT FROM (p_snapshot->>'total_credit_minor')::numeric THEN
  RAISE EXCEPTION 'Import totals or transaction grouping invalid' USING ERRCODE='22023';
 END IF;
END $$;

CREATE FUNCTION oneledger_import_private.stage(p_actor text,p_entity text,p_month text,p_filename text,p_raw bytea,p_snapshot jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE v_tier integer; v_hash text; v_batch integer; b public.import_batches%ROWTYPE; s oneledger_import_private.stages%ROWTYPE; v_status text; v_rev integer; v_now text:=statement_timestamp()::text;
BEGIN
 PERFORM 1 FROM oneledger_draft_private.scope(p_actor,p_entity,true);
 SELECT erp_tier INTO v_tier FROM public.subsidiaries WHERE subsidiary_id=p_entity FOR SHARE;
 IF p_entity='992580' OR v_tier IS NULL OR v_tier NOT BETWEEN 1 AND 4 OR p_filename IS NULL OR length(p_filename) NOT BETWEEN 1 AND 255
 OR p_raw IS NULL OR octet_length(p_raw) NOT BETWEEN 1 AND 2000000 OR p_month IS NULL OR p_month !~ '^[0-9]{4}-(0[1-9]|1[0-2])$' OR left(p_month,4)='0000' THEN
  RAISE EXCEPTION 'Invalid import' USING ERRCODE='22023';
 END IF;
 v_hash:=encode(sha256(p_raw),'hex');
 IF p_snapshot->>'file_sha256' IS DISTINCT FROM v_hash OR p_snapshot->>'entity' IS DISTINCT FROM p_entity
 OR p_snapshot->>'posting_month' IS DISTINCT FROM p_month OR p_snapshot->>'erp_tier' IS DISTINCT FROM v_tier::text
 OR jsonb_typeof(p_snapshot->'rows') IS DISTINCT FROM 'array' OR jsonb_array_length(p_snapshot->'rows') NOT BETWEEN 1 AND 5000 THEN
  RAISE EXCEPTION 'Invalid staged snapshot' USING ERRCODE='22023';
 END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended('import:'||p_entity,509009));
 SELECT * INTO b FROM public.import_batches WHERE subsidiary_id=p_entity AND file_sha256=v_hash FOR UPDATE;
 IF FOUND THEN
  SELECT * INTO s FROM oneledger_import_private.stages WHERE batch_id=b.batch_id FOR UPDATE;
  IF NOT FOUND OR b.uploaded_by<>p_actor OR b.posting_month<>p_month THEN RAISE EXCEPTION 'File already exists' USING ERRCODE='OL409'; END IF;
  IF b.status NOT IN ('draft','blocked','rejected') THEN RETURN jsonb_build_object('batch_id',b.batch_id,'revision',s.revision,'status',b.status,'replayed',true); END IF;
  IF s.snapshot=p_snapshot AND b.status<>'rejected' THEN RETURN jsonb_build_object('batch_id',b.batch_id,'revision',s.revision,'status',b.status,'replayed',true); END IF;
  v_batch:=b.batch_id; v_rev:=s.revision+1;
 ELSE
  v_rev:=1;
  INSERT INTO public.import_batches(subsidiary_id,erp_tier,filename,file_sha256,uploaded_by,uploaded_at,status,line_count,total_debits,total_credits,posting_month,description,modified_by,modified_at)
  VALUES(p_entity,v_tier,p_filename,v_hash,p_actor,v_now,'draft',jsonb_array_length(p_snapshot->'rows'),'0','0',p_month,'OneLedger CSV import',p_actor,v_now)
  RETURNING batch_id INTO v_batch;
 END IF;
 v_status:=CASE WHEN p_snapshot->'validation_passed'='true'::jsonb THEN 'draft' ELSE 'blocked' END;
 INSERT INTO oneledger_import_private.stages(batch_id,raw_file,snapshot,revision) VALUES(v_batch,p_raw,p_snapshot,v_rev)
 ON CONFLICT(batch_id) DO UPDATE SET snapshot=EXCLUDED.snapshot,revision=EXCLUDED.revision,reviewer=NULL,approved_snapshot=NULL,last_comment='';
 UPDATE public.import_batches SET status=v_status,erp_tier=v_tier,line_count=jsonb_array_length(p_snapshot->'rows'),total_debits=((p_snapshot->>'total_debit_minor')::numeric/100)::text,
 total_credits=((p_snapshot->>'total_credit_minor')::numeric/100)::text,modified_by=p_actor,modified_at=v_now WHERE batch_id=v_batch;
 INSERT INTO oneledger_import_private.events(batch_id,revision,actor,action,snapshot) VALUES(v_batch,v_rev,p_actor,'stage',p_snapshot);
 RETURN jsonb_build_object('batch_id',v_batch,'revision',v_rev,'status',v_status);
END $$;

CREATE FUNCTION oneledger_import_private.read_batches(p_actor text,p_entity text,p_batch integer)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE v_mode text; result jsonb;
BEGIN
 SELECT account_mode INTO v_mode FROM oneledger_draft_private.scope(p_actor,p_entity,false);
 SELECT COALESCE(jsonb_agg(z.item ORDER BY z.batch_id DESC),'[]'::jsonb) INTO result FROM (
 SELECT b.batch_id,jsonb_build_object('batch_id',b.batch_id,'filename',b.filename,'entity',b.subsidiary_id,'period',b.posting_month,
 'status',b.status,'revision',s.revision,'uploader',b.uploaded_by,'reviewer',s.reviewer,'comment',s.last_comment,
 'line_count',b.line_count,'total_debits',b.total_debits,'total_credits',b.total_credits,
 'requires_review',s.snapshot->'requires_review','own',b.uploaded_by=p_actor,
 'corporate',v_mode='corporate',
 'issue_count',jsonb_array_length(s.snapshot->'issues')) || CASE WHEN p_batch IS NULL THEN '{}'::jsonb ELSE jsonb_build_object('issues',s.snapshot->'issues','rows',
 (SELECT COALESCE(jsonb_agg(CASE WHEN v_mode='corporate' THEN x ELSE x-'corporate_code'-'mapping_revision' END ORDER BY (x->>'source_line')::integer),'[]'::jsonb)
 FROM jsonb_array_elements(s.snapshot->'rows') x),
 'history',(SELECT COALESCE(jsonb_agg(jsonb_build_object('action',e.action,'actor',e.actor,'at',e.occurred_at,'comment',e.comment) ORDER BY e.revision),'[]'::jsonb)
 FROM oneledger_import_private.events e WHERE e.batch_id=b.batch_id)) END AS item
 FROM public.import_batches b JOIN oneledger_import_private.stages s USING(batch_id)
 WHERE b.subsidiary_id=p_entity AND (b.uploaded_by=p_actor OR v_mode='corporate')
 AND (p_batch IS NULL OR b.batch_id=p_batch) ORDER BY CASE WHEN b.status IN ('blocked','pending_review','approved') THEN 0 ELSE 1 END,b.batch_id DESC LIMIT 100) z;
 RETURN result;
END $$;

CREATE FUNCTION oneledger_import_private.act(p_actor text,p_entity text,p_batch integer,p_revision integer,p_action text,p_comment text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE b public.import_batches%ROWTYPE; s oneledger_import_private.stages%ROWTYPE; v_mode text; v_tier integer; v_status text; v_rev integer;
 v_review boolean; r jsonb; raw jsonb; v_line integer; v_record integer; v_now text:=statement_timestamp()::text;
BEGIN
 SELECT account_mode INTO v_mode FROM oneledger_draft_private.scope(p_actor,p_entity,true);
 SELECT erp_tier INTO v_tier FROM public.subsidiaries WHERE subsidiary_id=p_entity FOR SHARE;
 PERFORM pg_advisory_xact_lock(hashtextextended('import:'||p_entity,509009));
 SELECT * INTO b FROM public.import_batches WHERE batch_id=p_batch AND subsidiary_id=p_entity FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Import not accessible' USING ERRCODE='42501'; END IF;
 SELECT * INTO s FROM oneledger_import_private.stages WHERE batch_id=p_batch FOR UPDATE;
 IF NOT FOUND OR (b.uploaded_by<>p_actor AND v_mode<>'corporate') THEN RAISE EXCEPTION 'Import not accessible' USING ERRCODE='42501'; END IF;
 IF p_action IS NULL OR p_action NOT IN ('request_post','approve','reject','post') OR p_revision IS NULL OR p_comment IS NULL OR length(p_comment)>2000 THEN
  RAISE EXCEPTION 'Invalid import action' USING ERRCODE='22023'; END IF;
 IF b.status='posted' AND b.posted_by=p_actor AND p_revision=s.revision-1 AND p_action IN ('post','request_post') THEN
  RETURN jsonb_build_object('batch_id',p_batch,'revision',s.revision,'status','posted','replayed',true); END IF;
 IF p_revision<>s.revision THEN RAISE EXCEPTION 'Import changed' USING ERRCODE='OL409'; END IF;
 v_rev:=s.revision+1;
 v_review:=EXISTS(SELECT 1 FROM jsonb_array_elements(s.snapshot->'rows') x WHERE x->'intercompany'='true'::jsonb);
 IF p_action='request_post' THEN
  IF b.uploaded_by<>p_actor OR b.status<>'draft' THEN RAISE EXCEPTION 'Owned valid draft required' USING ERRCODE='42501'; END IF;
  PERFORM oneledger_import_private.validate_snapshot(p_entity,b.posting_month,v_tier,s.snapshot);
  v_status:=CASE WHEN v_review THEN 'pending_review' ELSE 'posted' END;
 ELSIF p_action IN ('approve','reject') THEN
  IF v_mode<>'corporate' OR b.uploaded_by=p_actor OR b.status<>'pending_review' OR p_comment !~ '[^[:space:]]' THEN
   RAISE EXCEPTION 'Independent reviewer required' USING ERRCODE='42501'; END IF;
  IF p_action='approve' THEN
   PERFORM oneledger_import_private.validate_snapshot(p_entity,b.posting_month,v_tier,s.snapshot);
   v_status:='approved';
   UPDATE oneledger_import_private.stages SET reviewer=p_actor,approved_snapshot=s.snapshot WHERE batch_id=p_batch;
  ELSE v_status:='rejected'; END IF;
 ELSE
  IF v_mode<>'corporate' OR b.uploaded_by=p_actor OR b.status<>'approved' OR s.reviewer IS DISTINCT FROM p_actor OR s.approved_snapshot IS DISTINCT FROM s.snapshot THEN
   RAISE EXCEPTION 'Independent current approval required' USING ERRCODE='42501'; END IF;
  PERFORM oneledger_import_private.validate_snapshot(p_entity,b.posting_month,v_tier,s.snapshot);
  v_status:='posted';
 END IF;
 IF v_status IN ('pending_review','approved','posted') THEN
  IF EXISTS(SELECT 1 FROM jsonb_array_elements(s.snapshot->'rows') x JOIN public.transactions t
    ON t.subsidiary_id=p_entity AND t.transaction_id=x->'raw'->>'transaction_id')
   OR EXISTS(SELECT 1 FROM jsonb_array_elements(s.snapshot->'rows') x JOIN oneledger_import_private.claims c
    ON c.entity=p_entity AND c.transaction_id=x->'raw'->>'transaction_id') THEN
   RAISE EXCEPTION 'Duplicate or overlapping source transaction' USING ERRCODE='OL409';
  END IF;
 END IF;
 IF v_status='posted' THEN
  INSERT INTO oneledger_import_private.claims(entity,transaction_id,batch_id)
  SELECT DISTINCT p_entity,x->'raw'->>'transaction_id',p_batch FROM jsonb_array_elements(s.snapshot->'rows') x;
  FOR r IN SELECT value FROM jsonb_array_elements(s.snapshot->'rows') LOOP
   raw:=r->'raw';
   INSERT INTO public.import_lines(batch_id,source_line,transaction_id,source_account_code,account_code,debit_amount,credit_amount,transaction_date,user_id,intercompany_flag,notes)
   VALUES(p_batch,(r->>'source_line')::integer,raw->>'transaction_id',raw->>'account_code',r->>'corporate_code',raw->>'debit_amount',raw->>'credit_amount',raw->>'transaction_date',b.uploaded_by,
    CASE WHEN r->'intercompany'='true'::jsonb THEN 1 ELSE 0 END,COALESCE(raw->>'notes','')) RETURNING line_id INTO v_line;
   INSERT INTO public.transactions(subsidiary_id,transaction_id,account_code,debit_amount,credit_amount,transaction_date,user_id,intercompany_flag,batch_origin,batch_number,notes,posting_month,source_account_code,posted_by,posted_at,phase5_mapping_revision,phase5_counterparty)
   VALUES(p_entity,raw->>'transaction_id',r->>'corporate_code',(r->>'debit_minor')::numeric/100,(r->>'credit_minor')::numeric/100,raw->>'transaction_date',b.uploaded_by,
    CASE WHEN r->'intercompany'='true'::jsonb THEN 1 ELSE 0 END,'import',p_batch,COALESCE(raw->>'notes',''),b.posting_month,raw->>'account_code',p_actor,v_now,(r->>'mapping_revision')::bigint,r->>'resolved_counterparty')
   RETURNING record_id INTO v_record;
   INSERT INTO public.ledger_links(source_type,source_batch_id,line_id,transaction_record_id) VALUES('import',p_batch,v_line,v_record);
  END LOOP;
 END IF;
 UPDATE public.import_batches SET status=v_status,modified_by=p_actor,modified_at=v_now,
 posted_by=CASE WHEN v_status='posted' THEN p_actor ELSE posted_by END,posted_at=CASE WHEN v_status='posted' THEN v_now ELSE posted_at END WHERE batch_id=p_batch;
 UPDATE oneledger_import_private.stages SET revision=v_rev,last_comment=p_comment WHERE batch_id=p_batch;
 INSERT INTO oneledger_import_private.events(batch_id,revision,actor,action,comment,snapshot) VALUES(p_batch,v_rev,p_actor,p_action,p_comment,s.snapshot);
 RETURN jsonb_build_object('batch_id',p_batch,'revision',v_rev,'status',v_status);
END $$;

REVOKE ALL ON ALL FUNCTIONS IN SCHEMA oneledger_import_private FROM PUBLIC,anon,authenticated,service_role,oneledger_api,oneledger_fastapi;
GRANT USAGE ON SCHEMA oneledger_import_private TO oneledger_api;
GRANT EXECUTE ON FUNCTION oneledger_import_private.stage(text,text,text,text,bytea,jsonb),oneledger_import_private.read_batches(text,text,integer),oneledger_import_private.act(text,text,integer,integer,text,text) TO oneledger_api;
COMMIT;
