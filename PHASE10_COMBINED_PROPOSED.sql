-- PROPOSED ONLY. Phase 10 first increment: combined, before eliminations.
BEGIN;
DO $$ BEGIN IF current_user<>'postgres' THEN RAISE EXCEPTION 'Reviewed postgres owner required'; END IF; END $$;
CREATE FUNCTION oneledger_draft_private.combined_scope(p_actor text,p_entity text)
RETURNS text LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path=pg_catalog AS $$
DECLARE v_mode text;
BEGIN
 IF p_entity IS DISTINCT FROM '509000' THEN RAISE EXCEPTION 'Invalid reporting scope' USING ERRCODE='42501'; END IF;
 SELECT account_mode INTO v_mode FROM oneledger_draft_private.scope(p_actor,'992580',false);
 IF v_mode IS DISTINCT FROM 'corporate' THEN RAISE EXCEPTION 'Corporate reporting scope required' USING ERRCODE='42501'; END IF;
 IF (SELECT count(DISTINCT subsidiary_id) FROM public.subsidiaries WHERE subsidiary_id ~ '^(992580|5090(0[1-9]|[1-4][0-9]|50))$')<>51 THEN
  RAISE EXCEPTION 'Combined reporting registry incomplete' USING ERRCODE='22023';
 END IF;
 RETURN v_mode;
END $$;
CREATE FUNCTION oneledger_draft_private.combined_rows()
RETURNS TABLE(entity_id text,record_id integer,transaction_id text,period text,account_key text,code text,name text,section text,dr numeric,cr numeric,
 transaction_date text,notes text,batch_origin text,batch_number integer,cash_class text,inferred boolean,invalid boolean,closing_candidate boolean,related boolean)
LANGUAGE sql STABLE SECURITY INVOKER SET search_path=pg_catalog AS $$
 SELECT s.subsidiary_id,r.*,
  COALESCE(t.intercompany_flag=1,false) OR t.phase5_counterparty IS NOT NULL OR COALESCE(a.phase5_intercompany,false)
 FROM public.subsidiaries s
 CROSS JOIN LATERAL oneledger_draft_private.statement_rows(s.subsidiary_id,'corporate') r
 JOIN public.transactions t ON t.record_id=r.record_id AND t.subsidiary_id=s.subsidiary_id
 LEFT JOIN public.corporate_accounts a ON a.account_code=t.account_code
 WHERE s.subsidiary_id ~ '^(992580|5090(0[1-9]|[1-4][0-9]|50))$';
$$;
CREATE FUNCTION oneledger_draft_private.combined_financial_data(p_actor text,p_entity text,p_end text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE v_mode text; v_name text; result jsonb;
BEGIN
 v_mode:=oneledger_draft_private.combined_scope(p_actor,p_entity);
 IF p_end IS NULL OR p_end !~ '^[0-9]{4}-(0[1-9]|1[0-2])$' OR left(p_end,4)='0000' THEN RAISE EXCEPTION 'Invalid statement period' USING ERRCODE='22023'; END IF;
 v_name:='Bulldog Consolidated Holdings — combined before eliminations';
 WITH raw AS MATERIALIZED (SELECT * FROM oneledger_draft_private.combined_rows()),
 quality AS (
 SELECT count(*) FILTER(WHERE period IS NULL OR invalid) errors,
 count(*) FILTER(WHERE period<=p_end AND section='unknown') unknown_accounts,
 count(*) FILTER(WHERE period<=p_end AND inferred) inferred,
 count(*) FILTER(WHERE period<=p_end AND account_key='missing:') missing_source,
 count(*) FILTER(WHERE period<=p_end) posted_rows,
 count(*) FILTER(WHERE period<=p_end AND closing_candidate) closing_rows,
 count(*) FILTER(WHERE period<=p_end AND related) intercompany_rows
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
 SELECT jsonb_build_object('entity',p_entity,'entity_name',v_name,'mode',v_mode,'quality',to_jsonb(q),
 'accounts',COALESCE((SELECT jsonb_agg(to_jsonb(b) ORDER BY period,section,account_key) FROM buckets b),'[]'::jsonb),
 'cash',COALESCE((SELECT jsonb_agg(to_jsonb(c) ORDER BY period,cash_class,account_key) FROM cash c),'[]'::jsonb),
 'period_balances',COALESCE((SELECT jsonb_agg(to_jsonb(b) ORDER BY entity_id,period) FROM balance b),'[]'::jsonb))
 INTO result FROM quality q;
 RETURN result;
END $$;

CREATE FUNCTION oneledger_draft_private.combined_financial_detail(p_actor text,p_entity text,p_start text,p_end text,p_section text,p_account text,p_side text,p_offset integer,p_limit integer)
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
 WITH raw AS MATERIALIZED (SELECT * FROM oneledger_draft_private.combined_rows()),
 quality AS (SELECT count(*) FILTER(WHERE period IS NULL OR invalid) errors FROM raw),
 selected AS MATERIALIZED (
 SELECT r.* FROM raw r CROSS JOIN quality q WHERE q.errors=0 AND r.period BETWEEN p_start AND p_end AND r.account_key=p_account
 AND (r.section=p_section OR (r.section='cash' AND 'cf_'||r.cash_class=p_section))
 AND (p_side='net' OR (p_side='debit' AND r.dr>0) OR (p_side='credit' AND r.cr>0))
 ), page AS (SELECT * FROM selected ORDER BY period,transaction_date,record_id LIMIT p_limit OFFSET p_offset)
 SELECT jsonb_build_object('entity',p_entity,'start',p_start,'end',p_end,'account',p_account,'section',p_section,'side',p_side,'integrity_errors',q.errors,
 'total',(SELECT count(*) FROM selected),'debit',(SELECT COALESCE(sum(dr),0)::text FROM selected),'credit',(SELECT COALESCE(sum(cr),0)::text FROM selected),
 'rows',COALESCE((SELECT jsonb_agg(jsonb_build_object('entity_id',entity_id,'record_id',record_id,'transaction_id',transaction_id,'period',period,'code',code,'name',name,
 'debit',dr::text,'credit',cr::text,'date',transaction_date,'notes',notes,'batch_origin',batch_origin,'batch_number',batch_number) ORDER BY period,transaction_date,record_id) FROM page),'[]'::jsonb))
 INTO result FROM quality q;
 RETURN result;
END $$;
REVOKE ALL ON FUNCTION oneledger_draft_private.combined_scope(text,text),oneledger_draft_private.combined_rows(),oneledger_draft_private.combined_financial_data(text,text,text),oneledger_draft_private.combined_financial_detail(text,text,text,text,text,text,text,integer,integer) FROM PUBLIC,anon,authenticated,service_role,oneledger_api,oneledger_fastapi;
GRANT EXECUTE ON FUNCTION oneledger_draft_private.combined_financial_data(text,text,text),oneledger_draft_private.combined_financial_detail(text,text,text,text,text,text,text,integer,integer) TO oneledger_api;
COMMIT;
