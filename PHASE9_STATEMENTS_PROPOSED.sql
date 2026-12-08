-- PROPOSED ONLY. Phase 9 scoped, posted-ledger financial statements.
BEGIN;
DO $$ BEGIN IF current_user<>'postgres' THEN RAISE EXCEPTION 'Reviewed postgres owner required'; END IF; END $$;
-- Internal invoker helper: never grant callers direct access. Historical account
-- classification is immutable under COA controls; no current ERP remapping.
CREATE FUNCTION oneledger_draft_private.statement_rows(p_entity text,p_mode text)
RETURNS TABLE(record_id integer,transaction_id text,period text,account_key text,code text,name text,section text,dr numeric,cr numeric,
 transaction_date text,notes text,batch_origin text,batch_number integer,cash_class text,inferred boolean,invalid boolean,closing_candidate boolean)
LANGUAGE sql STABLE SECURITY INVOKER SET search_path=pg_catalog AS $$
 WITH base AS MATERIALIZED (
 SELECT t.record_id,t.transaction_id,t.transaction_date,t.notes,t.batch_origin,t.batch_number,t.account_code AS historical,
  t.debit_amount dr,t.credit_amount cr,(t.intercompany_flag=1 OR t.phase5_counterparty IS NOT NULL) AS related,
  CASE WHEN t.posting_month ~ '^[0-9]{4}-(0[1-9]|1[0-2])$' AND left(t.posting_month,4)<>'0000' THEN t.posting_month
   WHEN NULLIF(t.posting_month,'') IS NULL AND left(t.transaction_date,7) ~ '^[0-9]{4}-(0[1-9]|1[0-2])$' AND left(t.transaction_date,4)<>'0000' THEN left(t.transaction_date,7) END AS period,
  NULLIF(t.posting_month,'') IS NULL AS inferred,
  CASE WHEN p_mode='local' THEN CASE WHEN NULLIF(t.source_account_code,'') IS NULL THEN 'missing:' ELSE 'account:'||t.source_account_code END ELSE 'account:'||t.account_code END account_key,
  CASE WHEN p_mode='local' THEN NULLIF(t.source_account_code,'') ELSE t.account_code END code,
  CASE WHEN p_mode='local' AND NULLIF(t.source_account_code,'') IS NULL THEN 'Legacy source account unavailable' ELSE COALESCE(a.account_name,'Historical account unavailable') END name,
  CASE a.category
   WHEN 'Assets' THEN CASE WHEN t.account_code='10100' THEN 'cash' WHEN t.account_code IN ('10200','10300','10400','10500','10600') THEN 'current_assets'
    WHEN t.account_code IN ('11100','11200','11300','11400','11500','12100') THEN 'noncurrent_assets' ELSE 'other_assets' END
   WHEN 'Liabilities' THEN CASE WHEN t.account_code IN ('20100','20200','20300','20400','20500','20600') THEN 'current_liabilities'
    WHEN t.account_code IN ('21100','21200','21300') THEN 'noncurrent_liabilities' ELSE 'other_liabilities' END
   WHEN 'Equity' THEN 'equity'
   WHEN 'Revenue' THEN CASE WHEN t.account_code='41100' THEN 'other_income' WHEN t.account_code IN ('40100','40200','40300','40400') THEN 'revenue' ELSE 'other_revenue' END
   WHEN 'Expenses' THEN CASE WHEN t.account_code='50100' THEN 'cogs' WHEN t.account_code='51100' THEN 'interest' WHEN t.account_code='51200' THEN 'tax'
    WHEN t.account_code IN ('50200','50300','50400','50500','50600','50700','50800','50900','51000','51300') THEN 'operating_expenses' ELSE 'other_expenses' END
   ELSE 'unknown' END section,
  CASE WHEN t.account_code='10100' THEN 'cash'
   WHEN t.account_code IN ('10200','10300','10400','10500','20100','20200','20300','20400') OR a.category IN ('Revenue','Expenses') THEN 'operating'
   WHEN t.account_code IN ('11100','11300','12100') THEN 'investing'
   WHEN t.account_code IN ('20500','21100','30100','30200','30400') THEN 'financing'
   ELSE 'unclassified' END counterpart_class,
  (t.debit_amount::text IN ('NaN','Infinity','-Infinity') OR t.credit_amount::text IN ('NaN','Infinity','-Infinity') OR t.debit_amount<0 OR t.credit_amount<0
    OR t.debit_amount<>round(t.debit_amount,2) OR t.credit_amount<>round(t.credit_amount,2) OR (t.debit_amount>0)=(t.credit_amount>0)) AS invalid,
  CASE WHEN t.batch_origin='journal' AND EXISTS(SELECT 1 FROM oneledger_draft_private.drafts d WHERE d.batch_id=t.batch_number AND d.entity_id=p_entity)
    THEN 'J:'||t.batch_number::text
   WHEN t.batch_origin='import' AND EXISTS(SELECT 1 FROM oneledger_import_private.groups g JOIN public.import_batches b USING(batch_id)
      WHERE g.batch_id=t.batch_number AND b.subsidiary_id=p_entity AND g.transaction_id=t.transaction_id AND g.status='posted')
    THEN 'I:'||t.batch_number::text||':'||t.transaction_id
   ELSE 'L:'||t.record_id::text END AS group_key
 FROM public.transactions t LEFT JOIN public.corporate_accounts a ON a.account_code=t.account_code WHERE t.subsidiary_id=p_entity
 ), groups AS (
 SELECT b.period,b.group_key,
  CASE WHEN left(b.group_key,2)='L:' OR bool_or(b.invalid) OR sum(b.dr-b.cr)<>0 THEN 'unclassified'
   WHEN count(*) FILTER(WHERE b.counterpart_class<>'cash')=0 THEN 'transfer'
   WHEN bool_or(b.related) OR (count(*) FILTER(WHERE b.counterpart_class='cash' AND b.dr>0)>0 AND count(*) FILTER(WHERE b.counterpart_class='cash' AND b.cr>0)>0) THEN 'unclassified'
   WHEN count(DISTINCT b.counterpart_class) FILTER(WHERE b.counterpart_class<>'cash')=1
      THEN min(b.counterpart_class) FILTER(WHERE b.counterpart_class<>'cash')
   ELSE 'unclassified' END AS cash_class,
  bool_or(b.historical='30300') AND bool_or(b.section IN ('revenue','other_revenue','other_income','cogs','operating_expenses','other_expenses','interest','tax')) AS closing_candidate
 FROM base b GROUP BY b.period,b.group_key
 )
 SELECT b.record_id,b.transaction_id,b.period,b.account_key,b.code,b.name,b.section,b.dr,b.cr,b.transaction_date,b.notes,b.batch_origin,b.batch_number,
 CASE WHEN b.section='cash' THEN COALESCE(g.cash_class,'unclassified') END,b.inferred,b.invalid,COALESCE(g.closing_candidate,false)
 FROM base b LEFT JOIN groups g ON g.period IS NOT DISTINCT FROM b.period AND g.group_key=b.group_key;
$$;

CREATE FUNCTION oneledger_draft_private.financial_data(p_actor text,p_entity text,p_end text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE v_mode text; v_name text; result jsonb;
BEGIN
 SELECT account_mode INTO v_mode FROM oneledger_draft_private.scope(p_actor,p_entity,false);
 IF p_end IS NULL OR p_end !~ '^[0-9]{4}-(0[1-9]|1[0-2])$' OR left(p_end,4)='0000' THEN RAISE EXCEPTION 'Invalid statement period' USING ERRCODE='22023'; END IF;
 SELECT subsidiary_name INTO v_name FROM public.subsidiaries WHERE subsidiary_id=p_entity;
 WITH raw AS MATERIALIZED (SELECT * FROM oneledger_draft_private.statement_rows(p_entity,v_mode)),
 quality AS (
 SELECT count(*) FILTER(WHERE period IS NULL OR invalid) errors,
 count(*) FILTER(WHERE period<=p_end AND section='unknown') unknown_accounts,
 count(*) FILTER(WHERE period<=p_end AND inferred) inferred,
 count(*) FILTER(WHERE period<=p_end AND account_key='missing:') missing_source,
 count(*) FILTER(WHERE period<=p_end) posted_rows,
 count(*) FILTER(WHERE period<=p_end AND closing_candidate) closing_rows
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
 SELECT r.period,sum(r.dr-r.cr)::text net FROM raw r CROSS JOIN quality q WHERE q.errors=0 AND r.period<=p_end GROUP BY r.period
 )
 SELECT jsonb_build_object('entity',p_entity,'entity_name',v_name,'mode',v_mode,'quality',to_jsonb(q),
 'accounts',COALESCE((SELECT jsonb_agg(to_jsonb(b) ORDER BY period,section,account_key) FROM buckets b),'[]'::jsonb),
 'cash',COALESCE((SELECT jsonb_agg(to_jsonb(c) ORDER BY period,cash_class,account_key) FROM cash c),'[]'::jsonb),
 'period_balances',COALESCE((SELECT jsonb_agg(to_jsonb(b) ORDER BY period) FROM balance b),'[]'::jsonb))
 INTO result FROM quality q;
 RETURN result;
END $$;

CREATE FUNCTION oneledger_draft_private.financial_detail(p_actor text,p_entity text,p_start text,p_end text,p_section text,p_account text,p_side text,p_offset integer,p_limit integer)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE v_mode text; result jsonb;
BEGIN
 SELECT account_mode INTO v_mode FROM oneledger_draft_private.scope(p_actor,p_entity,false);
 IF p_start IS NULL OR p_end IS NULL OR p_start !~ '^[0-9]{4}-(0[1-9]|1[0-2])$' OR p_end !~ '^[0-9]{4}-(0[1-9]|1[0-2])$'
 OR left(p_start,4)='0000' OR left(p_end,4)='0000' OR p_start>p_end
 OR p_account IS NULL OR length(p_account)>136 OR (p_account<>'missing:' AND left(p_account,8)<>'account:')
 OR p_section IS NULL OR p_section NOT IN ('cash','current_assets','noncurrent_assets','other_assets','current_liabilities','noncurrent_liabilities','other_liabilities','equity','revenue','other_revenue','other_income','cogs','operating_expenses','other_expenses','interest','tax','cf_operating','cf_investing','cf_financing','cf_unclassified','cf_transfer')
 OR p_side IS NULL OR p_side NOT IN ('net','debit','credit')
 OR p_offset IS NULL OR p_offset NOT BETWEEN 0 AND 10000000 OR p_limit IS NULL OR p_limit NOT BETWEEN 1 AND 100 THEN
 RAISE EXCEPTION 'Invalid statement drill-down' USING ERRCODE='22023'; END IF;
 WITH raw AS MATERIALIZED (SELECT * FROM oneledger_draft_private.statement_rows(p_entity,v_mode)),
 quality AS (SELECT count(*) FILTER(WHERE period IS NULL OR invalid) errors FROM raw),
 selected AS MATERIALIZED (
 SELECT r.* FROM raw r CROSS JOIN quality q WHERE q.errors=0 AND r.period BETWEEN p_start AND p_end AND r.account_key=p_account
 AND (r.section=p_section OR (r.section='cash' AND 'cf_'||r.cash_class=p_section))
 AND (p_side='net' OR (p_side='debit' AND r.dr>0) OR (p_side='credit' AND r.cr>0))
 ), page AS (SELECT * FROM selected ORDER BY period,transaction_date,record_id LIMIT p_limit OFFSET p_offset)
 SELECT jsonb_build_object('entity',p_entity,'start',p_start,'end',p_end,'account',p_account,'section',p_section,'side',p_side,'integrity_errors',q.errors,
 'total',(SELECT count(*) FROM selected),'debit',(SELECT COALESCE(sum(dr),0)::text FROM selected),'credit',(SELECT COALESCE(sum(cr),0)::text FROM selected),
 'rows',COALESCE((SELECT jsonb_agg(jsonb_build_object('record_id',record_id,'transaction_id',transaction_id,'period',period,'code',code,'name',name,
 'debit',dr::text,'credit',cr::text,'date',transaction_date,'notes',notes,'batch_origin',batch_origin,'batch_number',batch_number) ORDER BY period,transaction_date,record_id) FROM page),'[]'::jsonb))
 INTO result FROM quality q;
 RETURN result;
END $$;
REVOKE ALL ON FUNCTION oneledger_draft_private.statement_rows(text,text),
 oneledger_draft_private.financial_data(text,text,text),oneledger_draft_private.financial_detail(text,text,text,text,text,text,text,integer,integer)
 FROM PUBLIC,anon,authenticated,service_role,oneledger_api,oneledger_fastapi;
GRANT EXECUTE ON FUNCTION oneledger_draft_private.financial_data(text,text,text),oneledger_draft_private.financial_detail(text,text,text,text,text,text,text,integer,integer) TO oneledger_api;
COMMIT;
