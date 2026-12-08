-- PROPOSED: isolated Alpha 2 only. Apply after Phase 5 partner migration.
BEGIN;
DO $$ BEGIN IF current_user<>'postgres' THEN RAISE EXCEPTION 'Run as reviewed postgres owner only'; END IF; END $$;
-- Posted transactions are the only accounting source. Never remap historical rows.
-- This private reader uses the existing authenticated actor scope, not browser claims.
CREATE FUNCTION oneledger_draft_private.ledger_report(p_actor text,p_entity text,p_month text,p_account text,p_offset integer,p_limit integer)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE v_mode text; v_tier integer; result jsonb;
BEGIN
 SELECT s.account_mode,s.erp_tier INTO v_mode,v_tier FROM oneledger_draft_private.scope(p_actor,p_entity,false) s;
 IF p_month IS NULL OR p_month !~ '^[0-9]{4}-(0[1-9]|1[0-2])$' OR left(p_month,4)='0000'
  OR p_offset IS NULL OR p_offset NOT BETWEEN 0 AND 1000000 OR p_limit IS NULL OR p_limit NOT BETWEEN 1 AND 250
  OR (p_account IS NOT NULL AND (length(p_account)>136 OR (p_account<>'missing:' AND left(p_account,8)<>'account:'))) THEN
  RAISE EXCEPTION 'Invalid ledger filter' USING ERRCODE='22023';
 END IF;
 WITH normalized AS MATERIALIZED (
  SELECT t.record_id,t.transaction_id,t.account_code AS historical_code,t.source_account_code,t.debit_amount AS dr,t.credit_amount AS cr,
    t.transaction_date,t.user_id,t.notes,t.intercompany_flag,t.phase5_counterparty,t.phase5_mapping_revision,t.phase5_reverses_record_id,
    t.batch_origin,t.batch_number,t.posted_by,t.posted_at,
    CASE WHEN t.posting_month ~ '^[0-9]{4}-(0[1-9]|1[0-2])$' AND left(t.posting_month,4)<>'0000' THEN t.posting_month
      WHEN NULLIF(t.posting_month,'') IS NULL AND left(t.transaction_date,7) ~ '^[0-9]{4}-(0[1-9]|1[0-2])$'
       AND left(t.transaction_date,4)<>'0000' THEN left(t.transaction_date,7) ELSE NULL END AS period,
    NULLIF(t.posting_month,'') IS NULL AS inferred_period,
    CASE WHEN v_mode='local' THEN CASE WHEN NULLIF(t.source_account_code,'') IS NULL THEN 'missing:' ELSE 'account:'||t.source_account_code END
     ELSE 'account:'||t.account_code END AS account_key,
    CASE WHEN v_mode='local' THEN NULLIF(t.source_account_code,'') ELSE t.account_code END AS visible_code,
    CASE WHEN v_mode='local' AND NULLIF(t.source_account_code,'') IS NULL THEN 'Legacy source account unavailable'
     ELSE COALESCE(a.account_name,'Historical account name unavailable') END AS visible_name,
    (t.debit_amount::text IN ('NaN','Infinity','-Infinity') OR t.credit_amount::text IN ('NaN','Infinity','-Infinity')
      OR t.debit_amount<0 OR t.credit_amount<0 OR t.debit_amount<>round(t.debit_amount,2) OR t.credit_amount<>round(t.credit_amount,2)) AS invalid_amount
  FROM public.transactions t LEFT JOIN public.corporate_accounts a ON a.account_code=t.account_code
  WHERE t.subsidiary_id=p_entity
 ), quality AS (
  SELECT count(*) FILTER(WHERE period IS NULL OR invalid_amount) AS errors,
   count(*) FILTER(WHERE inferred_period AND period<=p_month) AS inferred,
   count(*) FILTER(WHERE account_key='missing:' AND period<=p_month) AS missing_source FROM normalized
 ), included AS MATERIALIZED (
  SELECT n.* FROM normalized n CROSS JOIN quality q WHERE q.errors=0 AND n.period<=p_month
 ), accounts AS (
  SELECT account_key,visible_code,
    CASE WHEN count(DISTINCT historical_code)>1 AND v_mode='local' AND account_key<>'missing:' THEN 'Multiple historical account mappings'
     ELSE min(visible_name) END AS name,
    COALESCE(sum(dr-cr) FILTER(WHERE period<p_month),0) AS opening,
    COALESCE(sum(dr) FILTER(WHERE period=p_month),0) AS period_dr,
    COALESCE(sum(cr) FILTER(WHERE period=p_month),0) AS period_cr,
    sum(dr-cr) AS ending
  FROM included GROUP BY account_key,visible_code
 ), selected AS MATERIALIZED (
  SELECT * FROM included WHERE p_account IS NULL OR account_key=p_account
 ), totals AS (
  SELECT COALESCE(sum(dr-cr) FILTER(WHERE period<p_month),0) AS opening,
    COALESCE(sum(dr) FILTER(WHERE period=p_month),0) AS period_dr,
    COALESCE(sum(cr) FILTER(WHERE period=p_month),0) AS period_cr,
    COALESCE(sum(dr-cr),0) AS ending,
    count(*) FILTER(WHERE period=p_month) AS n
  FROM selected
 ), page AS (
  SELECT * FROM selected WHERE period=p_month ORDER BY transaction_date,record_id LIMIT p_limit OFFSET p_offset
 )
 SELECT jsonb_build_object('entity',p_entity,'period',p_month,'mode',v_mode,'account',p_account,
   'integrity_errors',q.errors,'inferred_period_rows',q.inferred,'missing_source_rows',q.missing_source,
   'accounts',COALESCE((SELECT jsonb_agg(jsonb_build_object('key',a.account_key,'code',a.visible_code,'name',a.name,
     'opening',a.opening::text,'period_debit',a.period_dr::text,'period_credit',a.period_cr::text,
     'ending',a.ending::text,'debit_balance',greatest(a.ending,0)::text,'credit_balance',greatest(-a.ending,0)::text) ORDER BY a.account_key) FROM accounts a),'[]'::jsonb),
   'tb_debit',COALESCE((SELECT sum(greatest(a.ending,0)) FROM accounts a),0)::text,
   'tb_credit',COALESCE((SELECT sum(greatest(-a.ending,0)) FROM accounts a),0)::text,
   'opening',t.opening::text,'period_debit',t.period_dr::text,'period_credit',t.period_cr::text,'ending',t.ending::text,'row_count',t.n,
   'rows',COALESCE((SELECT jsonb_agg(jsonb_build_object('record_id',p.record_id,'transaction_id',p.transaction_id,'account_key',p.account_key,
     'code',p.visible_code,'name',p.visible_name,'debit',p.dr::text,'credit',p.cr::text,'date',p.transaction_date,
     'notes',p.notes,'intercompany',p.intercompany_flag=1,'counterparty',p.phase5_counterparty,
     'mapping_revision',p.phase5_mapping_revision,'reverses_record_id',p.phase5_reverses_record_id,
     'batch_origin',p.batch_origin,'batch_number',p.batch_number,'user_id',p.user_id,'posted_by',p.posted_by,'posted_at',p.posted_at,
     'source_links',COALESCE((SELECT jsonb_agg(jsonb_build_object('type',l.source_type,'batch',l.source_batch_id,'line',l.line_id)
        ORDER BY l.source_type,l.source_batch_id,l.line_id) FROM public.ledger_links l WHERE l.transaction_record_id=p.record_id),'[]'::jsonb)
     ) ORDER BY p.transaction_date,p.record_id) FROM page p),'[]'::jsonb))
 INTO result FROM quality q CROSS JOIN totals t;
 RETURN result;
END $$;
REVOKE ALL ON FUNCTION oneledger_draft_private.ledger_report(text,text,text,text,integer,integer) FROM PUBLIC,anon,authenticated,service_role,oneledger_api,oneledger_fastapi;
GRANT EXECUTE ON FUNCTION oneledger_draft_private.ledger_report(text,text,text,text,integer,integer) TO oneledger_api;
COMMIT;
