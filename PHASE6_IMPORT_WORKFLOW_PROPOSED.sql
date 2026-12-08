-- REVISED proposed Phase 6 migration. Replaces earlier unexecuted candidate.
-- Apply only on isolated restored DB after all Phase 5 + reporting migrations.
BEGIN;
DO $$ BEGIN IF current_user<>'postgres' THEN RAISE EXCEPTION 'Reviewed postgres owner required'; END IF; END $$;
CREATE SCHEMA oneledger_import_private AUTHORIZATION postgres;
REVOKE ALL ON SCHEMA oneledger_import_private FROM PUBLIC,anon,authenticated,service_role,oneledger_api,oneledger_fastapi;
CREATE TABLE oneledger_import_private.stages (
 batch_id integer PRIMARY KEY REFERENCES public.import_batches(batch_id),
 raw_file bytea NOT NULL CHECK(octet_length(raw_file) BETWEEN 1 AND 2000000),
 snapshot jsonb NOT NULL, revision integer NOT NULL CHECK(revision>0)
);
CREATE TABLE oneledger_import_private.groups (
 batch_id integer NOT NULL REFERENCES oneledger_import_private.stages(batch_id),
 group_no integer NOT NULL CHECK(group_no>0), transaction_id text NOT NULL,
 snapshot jsonb NOT NULL, status text NOT NULL CHECK(status IN ('draft','blocked','pending_review','approved','posted','rejected','dismissed')),
 revision integer NOT NULL CHECK(revision>0), reviewer text, approved_snapshot jsonb, last_comment text NOT NULL DEFAULT '',
 posted_by text, posted_at timestamptz,
 PRIMARY KEY(batch_id,group_no)
);
CREATE TABLE oneledger_import_private.events (
 batch_id integer NOT NULL REFERENCES oneledger_import_private.stages(batch_id),
 group_no integer NOT NULL DEFAULT 0, revision integer NOT NULL, actor text NOT NULL,
 action text NOT NULL, comment text NOT NULL DEFAULT '', snapshot jsonb NOT NULL,
 occurred_at timestamptz NOT NULL DEFAULT statement_timestamp(),
 PRIMARY KEY(batch_id,group_no,revision)
);
CREATE TABLE oneledger_import_private.claims (
 entity text NOT NULL REFERENCES public.subsidiaries(subsidiary_id),
 transaction_id text NOT NULL, batch_id integer NOT NULL REFERENCES oneledger_import_private.stages(batch_id),
 PRIMARY KEY(entity,transaction_id)
);
ALTER TABLE oneledger_import_private.stages ENABLE ROW LEVEL SECURITY;
ALTER TABLE oneledger_import_private.groups ENABLE ROW LEVEL SECURITY;
ALTER TABLE oneledger_import_private.events ENABLE ROW LEVEL SECURITY;
ALTER TABLE oneledger_import_private.claims ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON ALL TABLES IN SCHEMA oneledger_import_private FROM PUBLIC,anon,authenticated,service_role,oneledger_api,oneledger_fastapi;
CREATE FUNCTION oneledger_import_private.validate_snapshot(p_entity text,p_month text,p_tier integer,p_snapshot jsonb)
RETURNS void LANGUAGE plpgsql SET search_path=pg_catalog AS $$
DECLARE r jsonb; raw jsonb; v_mapping record; cp text; resolved text; dr numeric; cr numeric; tx text; source_no integer; expected_flag boolean;
BEGIN
 IF p_tier IS NULL OR p_tier NOT BETWEEN 0 AND 4 OR (p_entity='992580') IS DISTINCT FROM (p_tier=0)
  OR p_snapshot->>'entity' IS DISTINCT FROM p_entity OR p_snapshot->>'posting_month' IS DISTINCT FROM p_month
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
   OR raw->>'debit_amount' !~ '^(|(?:0|[1-9][0-9]{0,11})([.][0-9]{1,2})?)$'
   OR raw->>'credit_amount' !~ '^(|(?:0|[1-9][0-9]{0,11})([.][0-9]{1,2})?)$' THEN
    RAISE EXCEPTION 'Invalid import row' USING ERRCODE='22023';
  END IF;
  dr:=COALESCE(NULLIF(raw->>'debit_amount',''),'0')::numeric; cr:=COALESCE(NULLIF(raw->>'credit_amount',''),'0')::numeric;
  IF (dr>0)=(cr>0) OR dr*100 IS DISTINCT FROM (r->>'debit_minor')::numeric OR cr*100 IS DISTINCT FROM (r->>'credit_minor')::numeric THEN
    RAISE EXCEPTION 'Invalid import amount' USING ERRCODE='22023';
  END IF;
  IF p_entity='992580' THEN
   SELECT a.account_code AS corporate_code,a.phase5_revision AS revision,a.phase5_intercompany INTO v_mapping
   FROM public.corporate_accounts a WHERE a.account_code=raw->>'account_code' AND a.active=1 FOR SHARE;
  ELSE
   SELECT m.corporate_code,m.revision,a.phase5_intercompany INTO v_mapping FROM public.tier_account_mappings m
   JOIN public.corporate_accounts a ON a.account_code=m.corporate_code
   WHERE m.tier=p_tier AND m.source_code=raw->>'account_code' AND m.revision>0
    AND m.approved_by IS NOT NULL AND m.approved_at IS NOT NULL AND a.active=1 FOR SHARE OF m,a;
  END IF;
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
 OR (SELECT count(DISTINCT x->'raw'->>'transaction_id') FROM jsonb_array_elements(p_snapshot->'rows') x)<>1
 OR (SELECT sum((x->>'debit_minor')::numeric) FROM jsonb_array_elements(p_snapshot->'rows') x)>99999999999999
 OR (SELECT sum((x->>'debit_minor')::numeric) FROM jsonb_array_elements(p_snapshot->'rows') x) IS DISTINCT FROM (p_snapshot->>'total_debit_minor')::numeric
 OR (SELECT sum((x->>'credit_minor')::numeric) FROM jsonb_array_elements(p_snapshot->'rows') x) IS DISTINCT FROM (p_snapshot->>'total_credit_minor')::numeric THEN
  RAISE EXCEPTION 'Import totals or transaction grouping invalid' USING ERRCODE='22023';
 END IF;
END $$;


CREATE FUNCTION oneledger_import_private.update_status(p_batch integer,p_actor text)
RETURNS text LANGUAGE plpgsql SET search_path=pg_catalog AS $$
DECLARE v_status text; v_posted integer; v_open integer; v_now text:=statement_timestamp()::text;
BEGIN
 SELECT count(*) FILTER(WHERE status='posted'),count(*) FILTER(WHERE status NOT IN ('posted','dismissed')) INTO v_posted,v_open FROM oneledger_import_private.groups WHERE batch_id=p_batch;
 v_status:=CASE WHEN v_posted>0 AND v_open=0 THEN 'posted'
 WHEN v_posted>0 THEN 'partial'
 WHEN EXISTS(SELECT 1 FROM oneledger_import_private.groups WHERE batch_id=p_batch AND status='pending_review') THEN 'pending_review'
 WHEN EXISTS(SELECT 1 FROM oneledger_import_private.groups WHERE batch_id=p_batch AND status='approved') THEN 'approved'
 WHEN EXISTS(SELECT 1 FROM oneledger_import_private.groups WHERE batch_id=p_batch AND status='blocked') THEN 'blocked'
 WHEN EXISTS(SELECT 1 FROM oneledger_import_private.groups WHERE batch_id=p_batch AND status='draft') THEN 'draft'
 WHEN EXISTS(SELECT 1 FROM oneledger_import_private.groups WHERE batch_id=p_batch AND status='rejected') THEN 'rejected'
 ELSE 'dismissed' END;
 UPDATE public.import_batches SET status=v_status,modified_by=p_actor,modified_at=v_now,
 posted_by=CASE WHEN v_status='posted' THEN p_actor ELSE posted_by END,
 posted_at=CASE WHEN v_status='posted' THEN v_now ELSE posted_at END WHERE batch_id=p_batch;
 RETURN v_status;
END $$;

CREATE FUNCTION oneledger_import_private.stage(p_actor text,p_entity text,p_month text,p_filename text,p_raw bytea,p_snapshot jsonb)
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
   RETURN jsonb_build_object('batch_id',b.batch_id,'revision',s.revision,'status',b.status,'replayed',true); END IF;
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
   IF g.status IN ('posted','approved','pending_review','dismissed') THEN CONTINUE; END IF;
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
 RETURN jsonb_build_object('batch_id',v_batch,'revision',v_rev,'status',v_status);
END $$;

-- This helper is private. Caller holds entity and group locks; only one source transaction per invocation.
CREATE FUNCTION oneledger_import_private.post_group(p_actor text,b public.import_batches,g oneledger_import_private.groups)
RETURNS void LANGUAGE plpgsql SET search_path=pg_catalog AS $$
DECLARE r jsonb; raw jsonb; v_line integer; v_record integer; v_now text:=statement_timestamp()::text;
BEGIN
 IF g.snapshot->'rows'->0->'raw'->>'transaction_id' IS DISTINCT FROM g.transaction_id THEN RAISE EXCEPTION 'Source group changed' USING ERRCODE='OL409'; END IF;
 IF EXISTS(SELECT 1 FROM public.transactions WHERE subsidiary_id=b.subsidiary_id AND transaction_id=g.transaction_id)
 OR EXISTS(SELECT 1 FROM oneledger_import_private.claims WHERE entity=b.subsidiary_id AND transaction_id=g.transaction_id) THEN
  RAISE EXCEPTION 'Duplicate or overlapping source transaction' USING ERRCODE='OL409'; END IF;
 INSERT INTO oneledger_import_private.claims(entity,transaction_id,batch_id) VALUES(b.subsidiary_id,g.transaction_id,b.batch_id);
 FOR r IN SELECT value FROM jsonb_array_elements(g.snapshot->'rows') LOOP
  raw:=r->'raw';
  INSERT INTO public.import_lines(batch_id,source_line,transaction_id,source_account_code,account_code,debit_amount,credit_amount,transaction_date,user_id,intercompany_flag,notes)
  VALUES(b.batch_id,(r->>'source_line')::integer,g.transaction_id,raw->>'account_code',r->>'corporate_code',raw->>'debit_amount',raw->>'credit_amount',raw->>'transaction_date',b.uploaded_by,
   CASE WHEN r->'intercompany'='true'::jsonb THEN 1 ELSE 0 END,COALESCE(raw->>'notes','')) RETURNING line_id INTO v_line;
  INSERT INTO public.transactions(subsidiary_id,transaction_id,account_code,debit_amount,credit_amount,transaction_date,user_id,intercompany_flag,batch_origin,batch_number,notes,posting_month,source_account_code,posted_by,posted_at,phase5_mapping_revision,phase5_counterparty)
  VALUES(b.subsidiary_id,g.transaction_id,r->>'corporate_code',(r->>'debit_minor')::numeric/100,(r->>'credit_minor')::numeric/100,raw->>'transaction_date',b.uploaded_by,
   CASE WHEN r->'intercompany'='true'::jsonb THEN 1 ELSE 0 END,'import',b.batch_id,COALESCE(raw->>'notes',''),b.posting_month,
   CASE WHEN b.subsidiary_id='992580' THEN NULL ELSE raw->>'account_code' END,p_actor,v_now,
   CASE WHEN b.subsidiary_id='992580' THEN NULL ELSE (r->>'mapping_revision')::bigint END,r->>'resolved_counterparty')
  RETURNING record_id INTO v_record;
  INSERT INTO public.ledger_links(source_type,source_batch_id,line_id,transaction_record_id) VALUES('import',b.batch_id,v_line,v_record);
 END LOOP;
END $$;

CREATE FUNCTION oneledger_import_private.act(p_actor text,p_entity text,p_batch integer,p_revision integer,p_action text,p_comment text,p_group integer DEFAULT NULL)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE b public.import_batches%ROWTYPE; s oneledger_import_private.stages%ROWTYPE; g oneledger_import_private.groups%ROWTYPE;
 v_mode text; v_tier integer; v_status text; v_next text; v_message text; v_action text; v_review boolean; v_n integer:=0;
BEGIN
 SELECT account_mode INTO v_mode FROM oneledger_draft_private.scope(p_actor,p_entity,true);
 SELECT CASE WHEN p_entity='992580' THEN 0 ELSE erp_tier END INTO v_tier FROM public.subsidiaries WHERE subsidiary_id=p_entity FOR SHARE;
 PERFORM pg_advisory_xact_lock(hashtextextended('import:'||p_entity,509009));
 SELECT * INTO b FROM public.import_batches WHERE batch_id=p_batch AND subsidiary_id=p_entity FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Import not accessible' USING ERRCODE='42501'; END IF;
 SELECT * INTO s FROM oneledger_import_private.stages WHERE batch_id=p_batch FOR UPDATE;
 IF NOT FOUND OR (b.uploaded_by<>p_actor AND v_mode<>'corporate') THEN RAISE EXCEPTION 'Import not accessible' USING ERRCODE='42501'; END IF;
 IF p_action IS NULL OR p_action NOT IN ('request_post','approve','reject','post','dismiss') OR p_revision IS NULL OR p_comment IS NULL OR length(p_comment)>2000 THEN RAISE EXCEPTION 'Invalid import action' USING ERRCODE='22023'; END IF;
 IF p_group IS NULL THEN
  IF p_action<>'request_post' OR b.uploaded_by<>p_actor THEN RAISE EXCEPTION 'Owned upload required' USING ERRCODE='42501'; END IF;
  IF p_revision<>s.revision THEN RAISE EXCEPTION 'Import changed' USING ERRCODE='OL409'; END IF;
 ELSE
  SELECT * INTO g FROM oneledger_import_private.groups WHERE batch_id=p_batch AND group_no=p_group FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Group not accessible' USING ERRCODE='42501'; END IF;
  IF p_action IN ('post','request_post') AND g.status='posted' AND g.posted_by=p_actor AND p_revision=g.revision-1 THEN
   RETURN jsonb_build_object('batch_id',p_batch,'revision',s.revision,'status',b.status,'replayed',true); END IF;
  IF g.revision<>p_revision THEN RAISE EXCEPTION 'Transaction changed' USING ERRCODE='OL409'; END IF;
 END IF;
 FOR g IN SELECT * FROM oneledger_import_private.groups WHERE batch_id=p_batch AND
  ((p_group IS NULL AND status='draft') OR group_no=p_group) ORDER BY group_no FOR UPDATE LOOP
  v_message:=p_comment; v_action:=p_action;
  v_review:=EXISTS(SELECT 1 FROM jsonb_array_elements(g.snapshot->'rows') x WHERE x->'intercompany'='true'::jsonb);
  IF p_action='request_post' THEN
   IF b.uploaded_by<>p_actor OR g.status<>'draft' THEN RAISE EXCEPTION 'Owned valid draft required' USING ERRCODE='42501'; END IF;
   v_next:=CASE WHEN v_review THEN 'pending_review' ELSE 'posted' END;
  ELSIF p_action='approve' THEN
   IF v_mode<>'corporate' OR b.uploaded_by=p_actor OR g.status<>'pending_review' OR p_comment !~ '[^[:space:]]' THEN RAISE EXCEPTION 'Independent review required' USING ERRCODE='42501'; END IF;
   v_next:='approved';
  ELSIF p_action='reject' THEN
   IF v_mode<>'corporate' OR b.uploaded_by=p_actor OR g.status NOT IN ('pending_review','approved') OR p_comment !~ '[^[:space:]]' THEN RAISE EXCEPTION 'Independent review required' USING ERRCODE='42501'; END IF;
   v_next:='rejected';
  ELSIF p_action='dismiss' THEN
   IF b.uploaded_by<>p_actor OR g.status NOT IN ('draft','blocked','rejected') OR p_comment !~ '[^[:space:]]' THEN RAISE EXCEPTION 'Owned unresolved transaction required' USING ERRCODE='42501'; END IF;
   v_next:='dismissed';
  ELSE
   IF v_mode<>'corporate' OR b.uploaded_by=p_actor OR g.status<>'approved' OR g.reviewer IS DISTINCT FROM p_actor OR g.approved_snapshot IS DISTINCT FROM g.snapshot THEN RAISE EXCEPTION 'Independent current approval required' USING ERRCODE='42501'; END IF;
   v_next:='posted';
  END IF;
  -- Each group has a savepoint. Expected validation failures block only that transaction.
  -- Unexpected database/integrity errors abort the request (including preceding group writes).
  IF v_next IN ('posted','pending_review','approved') THEN
   BEGIN
    PERFORM oneledger_import_private.validate_snapshot(p_entity,b.posting_month,v_tier,g.snapshot);
    IF EXISTS(SELECT 1 FROM public.transactions WHERE subsidiary_id=p_entity AND transaction_id=g.transaction_id)
      OR EXISTS(SELECT 1 FROM oneledger_import_private.claims WHERE entity=p_entity AND transaction_id=g.transaction_id) THEN
     RAISE EXCEPTION 'Duplicate source transaction' USING ERRCODE='OL409'; END IF;
    IF v_next='posted' THEN PERFORM oneledger_import_private.post_group(p_actor,b,g); END IF;
   EXCEPTION WHEN SQLSTATE 'OL409' OR SQLSTATE 'OL422' OR SQLSTATE 'OL423' OR SQLSTATE '22023' THEN
    v_next:='blocked'; v_action:='block'; v_message:=SQLERRM;
   END;
  END IF;
  UPDATE oneledger_import_private.groups SET status=v_next,revision=g.revision+1,last_comment=v_message,
   reviewer=CASE WHEN v_next='approved' THEN p_actor WHEN v_next='posted' THEN g.reviewer ELSE NULL END,
   approved_snapshot=CASE WHEN v_next='approved' THEN g.snapshot WHEN v_next='posted' THEN g.approved_snapshot ELSE NULL END,
   posted_by=CASE WHEN v_next='posted' THEN p_actor ELSE posted_by END,
   posted_at=CASE WHEN v_next='posted' THEN statement_timestamp() ELSE posted_at END
   WHERE batch_id=p_batch AND group_no=g.group_no;
  INSERT INTO oneledger_import_private.events(batch_id,group_no,revision,actor,action,comment,snapshot)
   VALUES(p_batch,g.group_no,g.revision+1,p_actor,v_action,v_message,g.snapshot);
  v_n:=v_n+1;
 END LOOP;
 v_status:=oneledger_import_private.update_status(p_batch,p_actor);
 RETURN jsonb_build_object('batch_id',p_batch,'revision',s.revision,'status',v_status,'processed',v_n);
END $$;

CREATE FUNCTION oneledger_import_private.read_batches(p_actor text,p_entity text,p_batch integer,p_offset integer DEFAULT 0)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE v_mode text; result jsonb;
BEGIN
 SELECT account_mode INTO v_mode FROM oneledger_draft_private.scope(p_actor,p_entity,false);
 IF p_offset IS NULL OR p_offset NOT BETWEEN 0 AND 10000000 THEN RAISE EXCEPTION 'Invalid page' USING ERRCODE='22023'; END IF;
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
 AND (p_batch IS NULL OR b.batch_id=p_batch) ORDER BY b.batch_id DESC LIMIT 100 OFFSET CASE WHEN p_batch IS NULL THEN p_offset ELSE 0 END) z;
 RETURN result;
END $$;

CREATE FUNCTION oneledger_import_private.review_count(p_actor text)
RETURNS bigint LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE v_role text; result bigint;
BEGIN
 SELECT role INTO v_role FROM public.users WHERE username=p_actor AND status='approved';
 IF v_role IS NULL THEN RAISE EXCEPTION 'Invalid actor' USING ERRCODE='42501'; END IF;
 IF v_role NOT IN ('admin','accountant') OR (v_role<>'admin' AND NOT EXISTS(SELECT 1 FROM public.entity_access WHERE username=p_actor AND entity_id='992580')) THEN RETURN 0; END IF;
 SELECT count(DISTINCT b.batch_id) INTO result FROM public.import_batches b JOIN oneledger_import_private.groups g USING(batch_id)
 WHERE (g.status='blocked' AND (v_role='admin' OR b.uploaded_by=p_actor))
 OR (g.status='pending_review' AND b.uploaded_by<>p_actor)
 OR (g.status='approved' AND b.uploaded_by<>p_actor AND g.reviewer=p_actor);
 RETURN result;
END $$;

-- Read posted source only; no access to other unposted transactions in the same file.
CREATE FUNCTION oneledger_import_private.source_batch(p_actor text,p_entity text,p_batch integer,p_offset integer)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE v_mode text; result jsonb;
BEGIN
 SELECT account_mode INTO v_mode FROM oneledger_draft_private.scope(p_actor,p_entity,false);
 IF p_offset IS NULL OR p_offset NOT BETWEEN 0 AND 10000000 THEN RAISE EXCEPTION 'Invalid page' USING ERRCODE='22023'; END IF;
 SELECT jsonb_build_object('batch_id',b.batch_id,'entity',b.subsidiary_id,'filename',b.filename,'period',b.posting_month,'uploader',b.uploaded_by,
 'file_sha256',b.file_sha256,'corporate',v_mode='corporate',
 'total_rows',(SELECT count(*) FROM public.transactions t WHERE t.subsidiary_id=p_entity AND t.batch_origin='import' AND t.batch_number=p_batch),
 'rows',(SELECT COALESCE(jsonb_agg(z.item ORDER BY z.record_id),'[]'::jsonb) FROM (
  SELECT t.record_id,jsonb_build_object('record_id',t.record_id,'transaction_id',t.transaction_id,'source_line',l.source_line,
  'source_account',CASE WHEN p_entity='992580' THEN t.account_code ELSE t.source_account_code END,
  'corporate_account',CASE WHEN v_mode='corporate' THEN t.account_code ELSE NULL END,
  'date',t.transaction_date,'debit',t.debit_amount::text,'credit',t.credit_amount::text,'notes',t.notes,'partner',t.phase5_counterparty,'posted_by',t.posted_by,'posted_at',t.posted_at) item
  FROM public.transactions t LEFT JOIN LATERAL (SELECT lk.line_id FROM public.ledger_links lk WHERE lk.transaction_record_id=t.record_id AND lk.source_type='import' AND lk.source_batch_id=p_batch ORDER BY lk.line_id LIMIT 1) k ON true
  LEFT JOIN public.import_lines l ON l.line_id=k.line_id AND l.batch_id=p_batch
  WHERE t.subsidiary_id=p_entity AND t.batch_origin='import' AND t.batch_number=p_batch ORDER BY t.record_id LIMIT 100 OFFSET p_offset)z))
 INTO result FROM public.import_batches b WHERE b.batch_id=p_batch AND b.subsidiary_id=p_entity
 AND EXISTS(SELECT 1 FROM public.transactions t WHERE t.subsidiary_id=p_entity AND t.batch_origin='import' AND t.batch_number=p_batch);
 IF NOT FOUND THEN RAISE EXCEPTION 'Posted import not accessible' USING ERRCODE='42501'; END IF;
 RETURN result;
END $$;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA oneledger_import_private FROM PUBLIC,anon,authenticated,service_role,oneledger_api,oneledger_fastapi;
GRANT USAGE ON SCHEMA oneledger_import_private TO oneledger_api;
GRANT EXECUTE ON FUNCTION oneledger_import_private.stage(text,text,text,text,bytea,jsonb),
 oneledger_import_private.read_batches(text,text,integer,integer),oneledger_import_private.act(text,text,integer,integer,text,text,integer),
 oneledger_import_private.review_count(text),oneledger_import_private.source_batch(text,text,integer,integer) TO oneledger_api;
COMMIT;
