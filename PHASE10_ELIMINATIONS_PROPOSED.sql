-- PROPOSED ONLY. Private, independently approved consolidation adjustments.
BEGIN;
DO $$ BEGIN IF current_user<>'postgres' THEN RAISE EXCEPTION 'Reviewed postgres owner required'; END IF; END $$;
CREATE TABLE oneledger_draft_private.elimination_journals (
 id uuid PRIMARY KEY,
 period text NOT NULL CHECK(period ~ '^[0-9]{4}-(0[1-9]|1[0-2])$' AND left(period,4)<>'0000'),
 kind text NOT NULL CHECK(kind IN ('match','manual','reversal')),
 request jsonb NOT NULL,
 lines jsonb NOT NULL CHECK(jsonb_typeof(lines)='array' AND jsonb_array_length(lines)>=2),
 source_ids integer[] NOT NULL,
 receivable_id integer REFERENCES public.transactions(record_id),
 payable_id integer REFERENCES public.transactions(record_id),
 original_id uuid REFERENCES oneledger_draft_private.elimination_journals(id),
 reference text NOT NULL CHECK(length(reference) BETWEEN 1 AND 500),
 rationale text NOT NULL CHECK(length(rationale) BETWEEN 1 AND 2000),
 maker text NOT NULL,
 submitted_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 status text NOT NULL DEFAULT 'pending' CHECK(status IN ('pending','approved','rejected')),
 reviewer text,
 decided_at timestamptz,
 decision_note text,
 CHECK((kind='match')=(receivable_id IS NOT NULL AND payable_id IS NOT NULL)),
 CHECK((kind='reversal')=(original_id IS NOT NULL)),
 CHECK((status='pending' AND reviewer IS NULL AND decided_at IS NULL AND decision_note IS NULL) OR
       (status IN ('approved','rejected') AND reviewer IS NOT NULL AND reviewer<>maker AND decided_at IS NOT NULL AND decision_note IS NOT NULL))
);
CREATE UNIQUE INDEX elimination_receivable_once ON oneledger_draft_private.elimination_journals(receivable_id) WHERE status IN ('pending','approved');
CREATE UNIQUE INDEX elimination_payable_once ON oneledger_draft_private.elimination_journals(payable_id) WHERE status IN ('pending','approved');
CREATE UNIQUE INDEX elimination_reversal_once ON oneledger_draft_private.elimination_journals(original_id) WHERE status IN ('pending','approved');
CREATE UNIQUE INDEX elimination_manual_reference_once ON oneledger_draft_private.elimination_journals(period,lower(btrim(reference))) WHERE kind='manual' AND status IN ('pending','approved');
CREATE INDEX elimination_period_status ON oneledger_draft_private.elimination_journals(period,status);
ALTER TABLE oneledger_draft_private.elimination_journals ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON oneledger_draft_private.elimination_journals FROM PUBLIC,anon,authenticated,service_role,oneledger_api,oneledger_fastapi;

CREATE FUNCTION oneledger_draft_private.elimination_writer(p_actor text,p_period text)
RETURNS void LANGUAGE plpgsql SECURITY INVOKER SET search_path=pg_catalog AS $$
DECLARE m text;
BEGIN
 PERFORM oneledger_draft_private.combined_scope(p_actor,'509000');
 SELECT account_mode INTO m FROM oneledger_draft_private.scope(p_actor,'992580',true);
 IF m IS DISTINCT FROM 'corporate' THEN RAISE EXCEPTION 'Corporate writer required' USING ERRCODE='42501'; END IF;
 IF p_period IS NULL OR p_period !~ '^[0-9]{4}-(0[1-9]|1[0-2])$' OR left(p_period,4)='0000'
 THEN RAISE EXCEPTION 'Invalid adjustment period' USING ERRCODE='22023'; END IF;
 LOCK TABLE public.period_locks IN SHARE MODE;
 IF EXISTS(SELECT 1 FROM public.period_locks WHERE posting_month=p_period) THEN
  RAISE EXCEPTION 'Adjustment period locked' USING ERRCODE='OL423';
 END IF;
END $$;

CREATE FUNCTION oneledger_draft_private.elimination_source_eligible(p_record integer)
RETURNS boolean LANGUAGE sql STABLE SECURITY INVOKER SET search_path=pg_catalog AS $$
 SELECT EXISTS(
  SELECT 1 FROM public.transactions t
  JOIN public.ledger_links k ON k.transaction_record_id=t.record_id
   AND k.source_type=t.batch_origin AND k.source_batch_id=t.batch_number
  WHERE t.record_id=p_record AND (
   (t.batch_origin='journal' AND EXISTS(
    SELECT 1 FROM oneledger_draft_private.drafts d
    JOIN public.journal_batches b ON b.batch_id=d.batch_id
    JOIN public.journal_lines l ON l.batch_id=b.batch_id AND l.line_id=k.line_id
    WHERE d.batch_id=t.batch_number AND d.entity_id=t.subsidiary_id AND l.subsidiary_id=t.subsidiary_id
     AND t.transaction_id='J-'||b.batch_id||'-'||l.line_id AND b.status='posted' AND b.deleted_at IS NULL))
   OR (t.batch_origin='import' AND EXISTS(
    SELECT 1 FROM oneledger_import_private.groups g
    JOIN public.import_batches b USING(batch_id)
    JOIN public.import_lines l ON l.batch_id=b.batch_id AND l.line_id=k.line_id AND l.transaction_id=g.transaction_id
    WHERE g.batch_id=t.batch_number AND b.subsidiary_id=t.subsidiary_id
     AND g.transaction_id=t.transaction_id AND g.status='posted'))));
$$;

-- Validate two exact reciprocal *movements* in the same posted month, not merely equal balances.
CREATE FUNCTION oneledger_draft_private.elimination_match_lines(p_period text,p_receivable integer,p_payable integer)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path=pg_catalog AS $$
DECLARE a public.transactions%ROWTYPE; b public.transactions%ROWTYPE; n numeric; result jsonb;
BEGIN
 SELECT * INTO a FROM public.transactions WHERE record_id=p_receivable;
 SELECT * INTO b FROM public.transactions WHERE record_id=p_payable;
 IF a.record_id IS NULL OR b.record_id IS NULL OR a.account_code IS DISTINCT FROM '10600' OR b.account_code IS DISTINCT FROM '20600'
 OR a.subsidiary_id IS NULL OR b.subsidiary_id IS NULL OR a.subsidiary_id=b.subsidiary_id
 OR a.subsidiary_id !~ '^(992580|5090(0[1-9]|[1-4][0-9]|50))$' OR b.subsidiary_id !~ '^(992580|5090(0[1-9]|[1-4][0-9]|50))$'
 OR a.phase5_counterparty IS DISTINCT FROM b.subsidiary_id OR b.phase5_counterparty IS DISTINCT FROM a.subsidiary_id
 OR a.posting_month IS DISTINCT FROM p_period OR b.posting_month IS DISTINCT FROM p_period
 OR a.batch_origin IS NULL OR a.batch_origin NOT IN ('journal','import') OR b.batch_origin IS NULL OR b.batch_origin NOT IN ('journal','import')
 OR a.batch_number IS NULL OR b.batch_number IS NULL
 OR NOT oneledger_draft_private.elimination_source_eligible(a.record_id) OR NOT oneledger_draft_private.elimination_source_eligible(b.record_id)
 OR a.debit_amount IS NULL OR a.credit_amount IS NULL OR b.debit_amount IS NULL OR b.credit_amount IS NULL
 OR a.debit_amount::text IN ('NaN','Infinity','-Infinity') OR a.credit_amount::text IN ('NaN','Infinity','-Infinity')
 OR b.debit_amount::text IN ('NaN','Infinity','-Infinity') OR b.credit_amount::text IN ('NaN','Infinity','-Infinity')
 OR least(a.debit_amount,a.credit_amount,b.debit_amount,b.credit_amount)<0
 OR (a.debit_amount>0)=(a.credit_amount>0) OR (b.debit_amount>0)=(b.credit_amount>0)
 THEN RAISE EXCEPTION 'Invalid reciprocal source records' USING ERRCODE='22023'; END IF;
 n:=a.debit_amount-a.credit_amount;
 IF n=0 OR n<>round(n,2) OR abs(n)>999999999999.99 OR n<>b.credit_amount-b.debit_amount
 THEN RAISE EXCEPTION 'Source movements do not agree exactly' USING ERRCODE='22023'; END IF;
 PERFORM 1 FROM public.corporate_accounts c WHERE c.account_code IN ('10600','20600') ORDER BY c.account_code FOR SHARE;
 SELECT jsonb_agg(jsonb_build_object('code',c.account_code,'name',c.account_name,
  'section',CASE WHEN c.account_code='10600' THEN 'current_assets' ELSE 'current_liabilities' END,
  'debit',(CASE WHEN c.account_code='10600' THEN greatest(-n,0) ELSE greatest(n,0) END)::text,
  'credit',(CASE WHEN c.account_code='10600' THEN greatest(n,0) ELSE greatest(-n,0) END)::text) ORDER BY c.account_code)
 INTO result FROM public.corporate_accounts c WHERE (c.account_code='10600' AND c.category='Assets' OR c.account_code='20600' AND c.category='Liabilities') AND c.active=1;
 IF COALESCE(jsonb_array_length(result),0)<>2 THEN RAISE EXCEPTION 'Reciprocal accounts unavailable' USING ERRCODE='22023'; END IF;
 RETURN result;
END $$;

CREATE FUNCTION oneledger_draft_private.elimination_manual_lines(p_lines jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path=pg_catalog AS $$
DECLARE item jsonb; result jsonb:='[]'::jsonb; code text; nm text; sec text; d numeric; c numeric; td numeric:=0; tc numeric:=0; seen text[]:=ARRAY[]::text[];
BEGIN
 IF p_lines IS NULL OR jsonb_typeof(p_lines)<>'array' THEN RAISE EXCEPTION 'Invalid adjustment lines' USING ERRCODE='22023'; END IF;
 IF jsonb_array_length(p_lines) NOT BETWEEN 2 AND 100 THEN RAISE EXCEPTION 'Use 2 to 100 adjustment lines' USING ERRCODE='22023'; END IF;
 FOR item IN SELECT value FROM jsonb_array_elements(p_lines) LOOP
  code:=item->>'account';
  IF code IS NULL OR code IN ('10100','10600','20600') OR code=ANY(seen)
   OR COALESCE(item->>'debit','') !~ '^(0|[1-9][0-9]{0,11})(\.[0-9]{1,2})?$'
   OR COALESCE(item->>'credit','') !~ '^(0|[1-9][0-9]{0,11})(\.[0-9]{1,2})?$'
  THEN RAISE EXCEPTION 'Invalid or unsupported adjustment account or amount' USING ERRCODE='22023'; END IF;
  d:=(item->>'debit')::numeric; c:=(item->>'credit')::numeric;
  IF (d>0)=(c>0) THEN RAISE EXCEPTION 'Each adjustment line must have one positive side' USING ERRCODE='22023'; END IF;
  SELECT a.account_name, CASE a.category
   WHEN 'Assets' THEN CASE WHEN a.account_code='10100' THEN 'cash' WHEN a.account_code IN ('10200','10300','10400','10500','10600') THEN 'current_assets'
    WHEN a.account_code IN ('11100','11200','11300','11400','11500','12100') THEN 'noncurrent_assets' ELSE 'other_assets' END
   WHEN 'Liabilities' THEN CASE WHEN a.account_code IN ('20100','20200','20300','20400','20500','20600') THEN 'current_liabilities'
    WHEN a.account_code IN ('21100','21200','21300') THEN 'noncurrent_liabilities' ELSE 'other_liabilities' END
   WHEN 'Equity' THEN 'equity'
   WHEN 'Revenue' THEN CASE WHEN a.account_code='41100' THEN 'other_income' WHEN a.account_code IN ('40100','40200','40300','40400') THEN 'revenue' ELSE 'other_revenue' END
   WHEN 'Expenses' THEN CASE WHEN a.account_code='50100' THEN 'cogs' WHEN a.account_code='51100' THEN 'interest' WHEN a.account_code='51200' THEN 'tax'
    WHEN a.account_code IN ('50200','50300','50400','50500','50600','50700','50800','50900','51000','51300') THEN 'operating_expenses' ELSE 'other_expenses' END
   ELSE 'unknown' END INTO nm,sec FROM public.corporate_accounts a WHERE a.account_code=code AND a.active=1 FOR SHARE;
  IF NOT FOUND OR sec IN ('unknown','cash') OR sec IS NULL THEN RAISE EXCEPTION 'Adjustment account unavailable' USING ERRCODE='22023'; END IF;
  seen:=array_append(seen,code); td:=td+d; tc:=tc+c;
  result:=result||jsonb_build_array(jsonb_build_object('code',code,'name',nm,'section',sec,'debit',d::text,'credit',c::text));
 END LOOP;
 IF td<>tc OR td=0 OR td>999999999999.99 THEN RAISE EXCEPTION 'Adjustment must balance exactly' USING ERRCODE='22023'; END IF;
 RETURN result;
END $$;

CREATE FUNCTION oneledger_draft_private.elimination_submit(p_actor text,p_id uuid,p_period text,p_kind text,p_reference text,p_rationale text,p_payload jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE j oneledger_draft_private.elimination_journals%ROWTYPE; orig oneledger_draft_private.elimination_journals%ROWTYPE;
 req jsonb; lines jsonb; ids integer[]:=ARRAY[]::integer[]; rid integer; pid integer; oid uuid; n integer;
BEGIN
 PERFORM oneledger_draft_private.elimination_writer(p_actor,p_period);
 IF p_id IS NULL OR p_kind IS NULL OR p_kind NOT IN ('match','manual','reversal')
 OR p_reference IS NULL OR length(btrim(p_reference)) NOT BETWEEN 1 AND 500 OR p_rationale IS NULL OR length(btrim(p_rationale)) NOT BETWEEN 1 AND 2000
 OR p_payload IS NULL OR jsonb_typeof(p_payload)<>'object'
 THEN RAISE EXCEPTION 'Invalid adjustment proposal' USING ERRCODE='22023'; END IF;
 req:=jsonb_build_object('period',p_period,'kind',p_kind,'reference',p_reference,'rationale',p_rationale,'payload',p_payload);
 PERFORM pg_advisory_xact_lock(509010);
 SELECT * INTO j FROM oneledger_draft_private.elimination_journals WHERE id=p_id FOR UPDATE;
 IF FOUND THEN
  IF j.maker=p_actor AND j.request=req THEN RETURN to_jsonb(j); END IF;
  RAISE EXCEPTION 'Proposal ID already used' USING ERRCODE='OL409';
 END IF;
 IF p_kind='match' THEN
  IF COALESCE(p_payload->>'receivable_id','') !~ '^[1-9][0-9]{0,9}$' OR COALESCE(p_payload->>'payable_id','') !~ '^[1-9][0-9]{0,9}$' THEN RAISE EXCEPTION 'Choose two source records' USING ERRCODE='22023'; END IF;
  rid:=(p_payload->>'receivable_id')::integer; pid:=(p_payload->>'payable_id')::integer; ids:=ARRAY[rid,pid];
  lines:=oneledger_draft_private.elimination_match_lines(p_period,rid,pid);
  IF EXISTS(SELECT 1 FROM oneledger_draft_private.elimination_journals e WHERE e.status IN ('pending','approved') AND (e.receivable_id=rid OR e.payable_id=pid))
  THEN RAISE EXCEPTION 'A source record already has an active match' USING ERRCODE='OL409'; END IF;
 ELSIF p_kind='manual' THEN
  IF COALESCE(p_payload->>'category','') NOT IN ('investment_equity','internal_income_expense','unrealized_profit','other')
  THEN RAISE EXCEPTION 'Choose an adjustment category' USING ERRCODE='22023'; END IF;
  IF jsonb_typeof(p_payload->'source_ids') IS DISTINCT FROM 'array' THEN RAISE EXCEPTION 'Source record list required' USING ERRCODE='22023'; END IF;
  IF jsonb_array_length(p_payload->'source_ids') NOT BETWEEN 1 AND 100 THEN RAISE EXCEPTION 'Reference 1 to 100 source records' USING ERRCODE='22023'; END IF;
  SELECT array_agg(value::integer ORDER BY value::integer) INTO ids FROM jsonb_array_elements_text(p_payload->'source_ids');
  SELECT count(DISTINCT t.record_id) INTO n FROM public.transactions t WHERE t.record_id=ANY(ids)
   AND t.subsidiary_id ~ '^(992580|5090(0[1-9]|[1-4][0-9]|50))$' AND t.posting_month ~ '^[0-9]{4}-(0[1-9]|1[0-2])$' AND t.posting_month<=p_period AND oneledger_draft_private.elimination_source_eligible(t.record_id);
  IF n<>cardinality(ids) THEN RAISE EXCEPTION 'Missing, duplicate or out-of-period source record' USING ERRCODE='22023'; END IF;
  lines:=oneledger_draft_private.elimination_manual_lines(p_payload->'lines');
 ELSIF p_kind='reversal' THEN
  oid:=(p_payload->>'original_id')::uuid;
  SELECT * INTO orig FROM oneledger_draft_private.elimination_journals WHERE id=oid FOR UPDATE;
  IF NOT FOUND OR orig.status<>'approved' OR orig.kind='reversal' OR orig.period>p_period THEN RAISE EXCEPTION 'Original approved adjustment unavailable' USING ERRCODE='22023'; END IF;
  IF EXISTS(SELECT 1 FROM oneledger_draft_private.elimination_journals WHERE original_id=oid AND status IN ('pending','approved'))
   THEN RAISE EXCEPTION 'An active reversal already exists' USING ERRCODE='OL409'; END IF;
  ids:=orig.source_ids;
  SELECT jsonb_agg(value||jsonb_build_object('debit',value->>'credit','credit',value->>'debit') ORDER BY ord) INTO lines FROM jsonb_array_elements(orig.lines) WITH ORDINALITY q(value,ord);
 END IF;
 INSERT INTO oneledger_draft_private.elimination_journals(id,period,kind,request,lines,source_ids,receivable_id,payable_id,original_id,reference,rationale,maker)
 VALUES(p_id,p_period,p_kind,req,lines,ids,rid,pid,oid,p_reference,p_rationale,p_actor) RETURNING * INTO j;
 RETURN to_jsonb(j);
END $$;

CREATE FUNCTION oneledger_draft_private.elimination_decide(p_actor text,p_id uuid,p_decision text,p_note text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE j oneledger_draft_private.elimination_journals%ROWTYPE; checked jsonb;
BEGIN
 -- Authenticate before reading proposal existence.
 PERFORM oneledger_draft_private.combined_scope(p_actor,'509000');
 PERFORM oneledger_draft_private.scope(p_actor,'992580',true);
 IF p_id IS NULL OR p_decision IS NULL OR p_decision NOT IN ('approved','rejected') OR p_note IS NULL OR length(btrim(p_note)) NOT BETWEEN 1 AND 2000
 THEN RAISE EXCEPTION 'Invalid review decision' USING ERRCODE='22023'; END IF;
 LOCK TABLE public.period_locks IN SHARE MODE;
 PERFORM pg_advisory_xact_lock(509010);
 SELECT * INTO j FROM oneledger_draft_private.elimination_journals WHERE id=p_id FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Proposal unavailable' USING ERRCODE='22023'; END IF;
 IF j.maker=p_actor THEN RAISE EXCEPTION 'Independent reviewer required' USING ERRCODE='42501'; END IF;
 IF j.status<>'pending' THEN
  IF j.reviewer=p_actor AND j.status=p_decision AND j.decision_note=p_note THEN RETURN to_jsonb(j); END IF;
  RAISE EXCEPTION 'Proposal already decided' USING ERRCODE='OL409';
 END IF;
 IF p_decision='approved' THEN
  PERFORM oneledger_draft_private.elimination_writer(p_actor,j.period);
  IF j.kind='match' THEN checked:=oneledger_draft_private.elimination_match_lines(j.period,j.receivable_id,j.payable_id);
  ELSIF j.kind='manual' THEN
   IF EXISTS(SELECT 1 FROM unnest(j.source_ids) AS s(record_id)
     WHERE NOT EXISTS(SELECT 1 FROM public.transactions t WHERE t.record_id=s.record_id
       AND t.subsidiary_id ~ '^(992580|5090(0[1-9]|[1-4][0-9]|50))$'
       AND t.posting_month ~ '^[0-9]{4}-(0[1-9]|1[0-2])$' AND t.posting_month<=j.period
       AND oneledger_draft_private.elimination_source_eligible(t.record_id)))
   THEN RAISE EXCEPTION 'Source or account changed; reject and resubmit' USING ERRCODE='OL409'; END IF;
   checked:=oneledger_draft_private.elimination_manual_lines(j.request->'payload'->'lines');
  ELSE checked:=j.lines; END IF;
  IF checked IS DISTINCT FROM j.lines THEN RAISE EXCEPTION 'Source or account changed; reject and resubmit' USING ERRCODE='OL409'; END IF;
 END IF;
 UPDATE oneledger_draft_private.elimination_journals SET status=p_decision,reviewer=p_actor,decided_at=clock_timestamp(),decision_note=p_note WHERE id=p_id RETURNING * INTO j;
 RETURN to_jsonb(j);
END $$;

CREATE FUNCTION oneledger_draft_private.elimination_workspace(p_actor text,p_period text,p_offset integer,p_limit integer,p_id uuid DEFAULT NULL)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE result jsonb;
BEGIN
 PERFORM oneledger_draft_private.combined_scope(p_actor,'509000');
 IF p_period IS NULL OR p_period !~ '^[0-9]{4}-(0[1-9]|1[0-2])$' OR left(p_period,4)='0000' OR p_offset IS NULL OR p_offset NOT BETWEEN 0 AND 10000000 OR p_limit IS NULL OR p_limit NOT BETWEEN 1 AND 100
 THEN RAISE EXCEPTION 'Invalid workspace filters' USING ERRCODE='22023'; END IF;
 WITH candidates AS MATERIALIZED (
 SELECT t.record_id,t.subsidiary_id,t.phase5_counterparty,t.transaction_id,t.account_code,t.debit_amount-t.credit_amount net
 FROM public.transactions t WHERE t.posting_month=p_period AND t.account_code IN ('10600','20600') AND t.phase5_counterparty IS NOT NULL
 AND t.phase5_counterparty<>t.subsidiary_id AND t.subsidiary_id ~ '^(992580|5090(0[1-9]|[1-4][0-9]|50))$'
 AND t.phase5_counterparty ~ '^(992580|5090(0[1-9]|[1-4][0-9]|50))$'
 AND t.batch_origin IN ('journal','import') AND t.batch_number IS NOT NULL AND t.transaction_id IS NOT NULL AND btrim(t.transaction_id)<>''
 AND t.debit_amount>=0 AND t.credit_amount>=0 AND (t.debit_amount>0)<>(t.credit_amount>0)
 AND (t.debit_amount-t.credit_amount)<>0 AND (t.debit_amount-t.credit_amount)=round(t.debit_amount-t.credit_amount,2)
 AND abs(t.debit_amount-t.credit_amount)<=999999999999.99
 AND oneledger_draft_private.elimination_source_eligible(t.record_id)
 AND NOT EXISTS(SELECT 1 FROM oneledger_draft_private.elimination_journals e WHERE e.status IN ('pending','approved') AND (e.receivable_id=t.record_id OR e.payable_id=t.record_id))
 ), possible AS (
 SELECT a.record_id receivable_id,b.record_id payable_id,a.subsidiary_id creditor,b.subsidiary_id debtor,a.transaction_id reference,a.net::text movement,
 count(*) OVER(PARTITION BY a.record_id) a_matches,count(*) OVER(PARTITION BY b.record_id) b_matches
 FROM candidates a JOIN candidates b ON a.subsidiary_id=b.phase5_counterparty AND b.subsidiary_id=a.phase5_counterparty AND a.transaction_id=b.transaction_id AND a.net=-b.net
 WHERE a.account_code='10600' AND b.account_code='20600'
 ), suggestions AS (SELECT * FROM possible WHERE a_matches=1 AND b_matches=1 ORDER BY receivable_id,payable_id LIMIT 101),
 selected AS (SELECT * FROM oneledger_draft_private.elimination_journals WHERE period=p_period AND (p_id IS NULL OR id=p_id) ORDER BY submitted_at DESC,id LIMIT p_limit OFFSET p_offset)
 SELECT jsonb_build_object('period',p_period,'locked',EXISTS(SELECT 1 FROM public.period_locks WHERE posting_month=p_period),
 'total',(SELECT count(*) FROM oneledger_draft_private.elimination_journals WHERE period=p_period AND (p_id IS NULL OR id=p_id)),
 'pending',(SELECT count(*) FROM oneledger_draft_private.elimination_journals WHERE period=p_period AND (p_id IS NULL OR id=p_id) AND status='pending'),
 'entries',COALESCE((SELECT jsonb_agg(to_jsonb(j)||jsonb_build_object('sources',COALESCE((SELECT jsonb_agg(jsonb_build_object('record_id',t.record_id,'entity',t.subsidiary_id,'transaction_id',t.transaction_id,'account',t.account_code,'period',t.posting_month,'partner',t.phase5_counterparty,'debit',t.debit_amount::text,'credit',t.credit_amount::text,'batch_origin',t.batch_origin,'batch_number',t.batch_number) ORDER BY t.record_id) FROM public.transactions t WHERE t.record_id=ANY(j.source_ids)),'[]'::jsonb)) ORDER BY submitted_at DESC,id) FROM selected j),'[]'::jsonb),
 'suggestions',COALESCE((SELECT jsonb_agg(to_jsonb(q) ORDER BY receivable_id,payable_id) FROM (SELECT * FROM suggestions LIMIT 100) q),'[]'::jsonb),
 'suggestions_truncated',(SELECT count(*)>100 FROM suggestions))
 INTO result;
 RETURN result;
END $$;

-- Approved adjustments form a separate reporting ledger, not legal entity postings.
CREATE FUNCTION oneledger_draft_private.adjusted_rows()
RETURNS TABLE(entity_id text,record_id integer,transaction_id text,period text,account_key text,code text,name text,section text,dr numeric,cr numeric,
 transaction_date text,notes text,batch_origin text,batch_number integer,cash_class text,inferred boolean,invalid boolean,closing_candidate boolean,related boolean,row_key text)
LANGUAGE sql STABLE SECURITY INVOKER SET search_path=pg_catalog AS $$
 SELECT r.*,'L:'||r.record_id::text FROM oneledger_draft_private.combined_rows() r
 UNION ALL
 SELECT '509000',NULL::integer,'ELIM:'||j.id::text,j.period,'account:'||(l.value->>'code'),l.value->>'code',l.value->>'name',l.value->>'section',
 (l.value->>'debit')::numeric,(l.value->>'credit')::numeric,j.period||'-01',j.reference||' · '||j.rationale,'elimination',NULL::integer,NULL::text,false,false,false,false,
 'E:'||j.id::text||':'||l.ord::text
 FROM oneledger_draft_private.elimination_journals j CROSS JOIN LATERAL jsonb_array_elements(j.lines) WITH ORDINALITY l(value,ord)
 WHERE j.status='approved';
$$;
CREATE FUNCTION oneledger_draft_private.adjusted_financial_data(p_actor text,p_entity text,p_end text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE v_mode text; v_name text; result jsonb;
BEGIN
 v_mode:=oneledger_draft_private.combined_scope(p_actor,p_entity);
 IF p_end IS NULL OR p_end !~ '^[0-9]{4}-(0[1-9]|1[0-2])$' OR left(p_end,4)='0000' THEN RAISE EXCEPTION 'Invalid statement period' USING ERRCODE='22023'; END IF;
 v_name:='Bulldog Consolidated Holdings — after approved adjustments';
 WITH raw AS MATERIALIZED (SELECT * FROM oneledger_draft_private.adjusted_rows()),
 quality AS (
 SELECT count(*) FILTER(WHERE period IS NULL OR invalid) errors,
 count(*) FILTER(WHERE period<=p_end AND section='unknown') unknown_accounts,
 count(*) FILTER(WHERE period<=p_end AND inferred) inferred,
 count(*) FILTER(WHERE period<=p_end AND account_key='missing:') missing_source,
 count(*) FILTER(WHERE period<=p_end) posted_rows,
 count(*) FILTER(WHERE period<=p_end AND closing_candidate) closing_rows,
 count(*) FILTER(WHERE period<=p_end AND related) intercompany_rows,
 count(*) FILTER(WHERE period<=p_end AND batch_origin='elimination') adjustment_rows
 FROM raw
 ), buckets AS (
 SELECT r.period,r.section,r.account_key,r.code,
 CASE WHEN count(DISTINCT r.name)>1 THEN 'Multiple historical account names' ELSE min(r.name) END name,
 sum(r.dr)::text debit,sum(r.cr)::text credit
 FROM raw r CROSS JOIN quality q WHERE q.errors=0 AND r.period<=p_end
 GROUP BY r.period,r.section,r.account_key,r.code
 ), cash AS (
 SELECT r.period,r.cash_class,r.account_key,r.code,
 CASE WHEN count(DISTINCT r.name)>1 THEN 'Multiple historical account names' ELSE min(r.name) END name,
 sum(r.dr)::text debit,sum(r.cr)::text credit,count(*) n
 FROM raw r CROSS JOIN quality q WHERE q.errors=0 AND r.period<=p_end AND r.section='cash'
 GROUP BY r.period,r.cash_class,r.account_key,r.code
 ), balance AS (
 SELECT r.entity_id,r.period,sum(r.dr-r.cr)::text net FROM raw r CROSS JOIN quality q WHERE q.errors=0 AND r.period<=p_end GROUP BY r.entity_id,r.period
 )
 SELECT jsonb_build_object('basis','adjusted','entity',p_entity,'entity_name',v_name,'mode',v_mode,'quality',to_jsonb(q),
 'accounts',COALESCE((SELECT jsonb_agg(to_jsonb(b) ORDER BY period,section,account_key) FROM buckets b),'[]'::jsonb),
 'cash',COALESCE((SELECT jsonb_agg(to_jsonb(c) ORDER BY period,cash_class,account_key) FROM cash c),'[]'::jsonb),
 'period_balances',COALESCE((SELECT jsonb_agg(to_jsonb(b) ORDER BY entity_id,period) FROM balance b),'[]'::jsonb))
 INTO result FROM quality q;
 RETURN result;
END $$;

CREATE FUNCTION oneledger_draft_private.adjusted_financial_detail(p_actor text,p_entity text,p_start text,p_end text,p_section text,p_account text,p_side text,p_offset integer,p_limit integer)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE v_mode text; result jsonb;
BEGIN
 v_mode:=oneledger_draft_private.combined_scope(p_actor,p_entity);
 IF p_start IS NULL OR p_end IS NULL OR p_start !~ '^[0-9]{4}-(0[1-9]|1[0-2])$' OR p_end !~ '^[0-9]{4}-(0[1-9]|1[0-2])$'
 OR left(p_start,4)='0000' OR left(p_end,4)='0000' OR p_start>p_end
 OR p_account IS NULL OR length(p_account)>136 OR (p_account<>'missing:' AND left(p_account,8)<>'account:')
 OR p_section IS NULL OR p_section NOT IN ('cash','current_assets','noncurrent_assets','other_assets','current_liabilities','noncurrent_liabilities','other_liabilities','equity','revenue','other_revenue','other_income','cogs','operating_expenses','other_expenses','interest','tax','cf_operating','cf_investing','cf_financing','cf_unclassified','cf_transfer')
 OR p_side IS NULL OR p_side NOT IN ('net','debit','credit')
 OR p_offset IS NULL OR p_offset NOT BETWEEN 0 AND 10000000 OR p_limit IS NULL OR p_limit NOT BETWEEN 1 AND 100 THEN
 RAISE EXCEPTION 'Invalid statement drill-down' USING ERRCODE='22023'; END IF;
 WITH raw AS MATERIALIZED (SELECT * FROM oneledger_draft_private.adjusted_rows()),
 quality AS (SELECT count(*) FILTER(WHERE period IS NULL OR invalid) errors FROM raw),
 selected AS MATERIALIZED (
 SELECT r.* FROM raw r CROSS JOIN quality q WHERE q.errors=0 AND r.period BETWEEN p_start AND p_end AND r.account_key=p_account
 AND (r.section=p_section OR (r.section='cash' AND 'cf_'||r.cash_class=p_section))
 AND (p_side='net' OR (p_side='debit' AND r.dr>0) OR (p_side='credit' AND r.cr>0))
 ), page AS (SELECT * FROM selected ORDER BY period,transaction_date,row_key LIMIT p_limit OFFSET p_offset)
 SELECT jsonb_build_object('entity',p_entity,'start',p_start,'end',p_end,'account',p_account,'section',p_section,'side',p_side,'integrity_errors',q.errors,
 'total',(SELECT count(*) FROM selected),'debit',(SELECT COALESCE(sum(dr),0)::text FROM selected),'credit',(SELECT COALESCE(sum(cr),0)::text FROM selected),
 'rows',COALESCE((SELECT jsonb_agg(jsonb_build_object('row_key',row_key,'entity_id',entity_id,'record_id',record_id,'transaction_id',transaction_id,'period',period,'code',code,'name',name,
 'debit',dr::text,'credit',cr::text,'date',transaction_date,'notes',notes,'batch_origin',batch_origin,'batch_number',batch_number) ORDER BY period,transaction_date,row_key) FROM page),'[]'::jsonb))
 INTO result FROM quality q;
 RETURN result;
END $$;
-- Extend the original read-only report without replacing its verified function.
CREATE FUNCTION oneledger_draft_private.adjustment_reconciliation(p_actor text,p_end text,p_pair text,p_offset integer,p_limit integer)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE base jsonb; result jsonb;
BEGIN
 base:=oneledger_draft_private.intercompany_reconciliation(p_actor,p_end,p_pair,p_offset,p_limit);
 IF (base->>'integrity_errors')::integer>0 THEN RETURN base; END IF;
 WITH matches AS MATERIALIZED (
  SELECT e.id,e.period,e.status,e.receivable_id,e.payable_id,
    a.subsidiary_id||':'||b.subsidiary_id pair_key,a.debit_amount-a.credit_amount movement,
    EXISTS(SELECT 1 FROM oneledger_draft_private.elimination_journals v WHERE v.original_id=e.id AND v.status='approved' AND v.period<=p_end) reversed
  FROM oneledger_draft_private.elimination_journals e JOIN public.transactions a ON a.record_id=e.receivable_id
  JOIN public.transactions b ON b.record_id=e.payable_id
  WHERE e.kind='match' AND e.status IN ('pending','approved') AND e.period<=p_end
 ), sums AS (
  SELECT pair_key,count(*) FILTER(WHERE status='approved' AND NOT reversed) approved_matches,
   count(*) FILTER(WHERE status='pending') pending_matches,
   COALESCE(sum(movement) FILTER(WHERE status='approved' AND NOT reversed),0) eliminated
  FROM matches GROUP BY pair_key
 ), pairs AS (
  SELECT p.value||jsonb_build_object(
    'approved_matches',COALESCE(s.approved_matches,0),'pending_matches',COALESCE(s.pending_matches,0),
    'eliminated',COALESCE(s.eliminated,0)::text,
    'remaining_receivable',((p.value->>'receivable')::numeric-COALESCE(s.eliminated,0))::text,
    'remaining_payable',((p.value->>'payable')::numeric-COALESCE(s.eliminated,0))::text,
    'unmatched_lines',greatest(0,(p.value->>'receivable_lines')::bigint+(p.value->>'payable_lines')::bigint-2*COALESCE(s.approved_matches,0))
   ) value,p.ord FROM jsonb_array_elements(base->'pairs') WITH ORDINALITY p(value,ord)
   LEFT JOIN sums s ON s.pair_key=p.value->>'pair_key'
 ), evidence AS (
  SELECT e.value||jsonb_build_object('match_status',CASE WHEN m.id IS NULL THEN 'unmatched' WHEN m.reversed THEN 'reversed' ELSE m.status END,
    'elimination_id',m.id,'elimination_period',m.period) value,e.ord
  FROM jsonb_array_elements(base->'rows') WITH ORDINALITY e(value,ord)
  LEFT JOIN matches m ON (e.value->>'record_id')::integer IN (m.receivable_id,m.payable_id)
 )
 SELECT base||jsonb_build_object('adjustments_enabled',true,
  'pairs',COALESCE((SELECT jsonb_agg(value ORDER BY ord) FROM pairs),'[]'::jsonb),
  'rows',COALESCE((SELECT jsonb_agg(value ORDER BY ord) FROM evidence),'[]'::jsonb),
  'approved_matches',(SELECT count(*) FROM matches WHERE status='approved' AND NOT reversed),
  'pending_matches',(SELECT count(*) FROM matches WHERE status='pending'),
  'unmatched_lines',greatest(0,(base->>'related_rows')::bigint-2*(SELECT count(*) FROM matches WHERE status='approved' AND NOT reversed)))
 INTO result;
 RETURN result;
END $$;
REVOKE ALL ON FUNCTION oneledger_draft_private.adjustment_reconciliation(text,text,text,integer,integer),oneledger_draft_private.elimination_source_eligible(integer),oneledger_draft_private.elimination_writer(text,text),oneledger_draft_private.elimination_match_lines(text,integer,integer),oneledger_draft_private.elimination_manual_lines(jsonb),oneledger_draft_private.adjusted_rows(),oneledger_draft_private.elimination_submit(text,uuid,text,text,text,text,jsonb),oneledger_draft_private.elimination_decide(text,uuid,text,text),oneledger_draft_private.elimination_workspace(text,text,integer,integer,uuid),oneledger_draft_private.adjusted_financial_data(text,text,text),oneledger_draft_private.adjusted_financial_detail(text,text,text,text,text,text,text,integer,integer) FROM PUBLIC,anon,authenticated,service_role,oneledger_api,oneledger_fastapi;
GRANT EXECUTE ON FUNCTION oneledger_draft_private.adjustment_reconciliation(text,text,text,integer,integer),oneledger_draft_private.elimination_submit(text,uuid,text,text,text,text,jsonb),oneledger_draft_private.elimination_decide(text,uuid,text,text),oneledger_draft_private.elimination_workspace(text,text,integer,integer,uuid),oneledger_draft_private.adjusted_financial_data(text,text,text),oneledger_draft_private.adjusted_financial_detail(text,text,text,text,text,text,text,integer,integer) TO oneledger_api;
COMMIT;
