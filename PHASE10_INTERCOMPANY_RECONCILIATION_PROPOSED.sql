-- PROPOSED ONLY: read-only corporate reconciliation of reciprocal due-to/from balances.
BEGIN;
DO $$ BEGIN IF current_user<>'postgres' THEN RAISE EXCEPTION 'Reviewed postgres owner required'; END IF; END $$;
CREATE FUNCTION oneledger_draft_private.intercompany_reconciliation(p_actor text,p_end text,p_pair text,p_offset integer,p_limit integer)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE v_mode text; result jsonb;
BEGIN
 v_mode:=oneledger_draft_private.combined_scope(p_actor,'509000');
 IF p_end IS NULL OR p_end !~ '^[0-9]{4}-(0[1-9]|1[0-2])$' OR left(p_end,4)='0000'
 OR (p_pair IS NOT NULL AND p_pair<>'exceptions' AND p_pair !~ '^(992580|5090(0[1-9]|[1-4][0-9]|50)):(992580|5090(0[1-9]|[1-4][0-9]|50))$')
 OR p_offset IS NULL OR p_offset NOT BETWEEN 0 AND 10000000 OR p_limit IS NULL OR p_limit NOT BETWEEN 1 AND 100
 THEN RAISE EXCEPTION 'Invalid reconciliation filters' USING ERRCODE='22023'; END IF;
 IF p_pair IS NOT NULL AND p_pair<>'exceptions' AND split_part(p_pair,':',1)=split_part(p_pair,':',2) THEN
 RAISE EXCEPTION 'Invalid reciprocal pair' USING ERRCODE='22023'; END IF;
 WITH raw AS MATERIALIZED (
  SELECT r.*,NULLIF(t.phase5_counterparty,'') partner,
   CASE WHEN r.code='10600' AND r.section='current_assets' THEN 'receivable'
        WHEN r.code='20600' AND r.section='current_liabilities' THEN 'payable' ELSE 'other' END kind
  FROM oneledger_draft_private.combined_rows() r
  JOIN public.transactions t ON t.record_id=r.record_id AND t.subsidiary_id=r.entity_id
  WHERE r.related OR r.code IN ('10600','20600')
 ), quality AS (
  SELECT count(*) FILTER(WHERE period IS NULL OR (period<=p_end AND (invalid IS DISTINCT FROM false OR section='unknown'))) errors,
         count(*) FILTER(WHERE period<=p_end AND inferred) inferred
  FROM raw
 ), classified AS MATERIALIZED (
  SELECT r.*,
   CASE WHEN kind='other' THEN 'other_related_activity'
        WHEN partner IS NULL THEN 'missing_partner'
        WHEN partner=entity_id OR partner !~ '^(992580|5090(0[1-9]|[1-4][0-9]|50))$' THEN 'invalid_partner'
        ELSE NULL END exception,
   CASE WHEN kind='receivable' THEN entity_id WHEN kind='payable' THEN partner END creditor,
   CASE WHEN kind='receivable' THEN partner WHEN kind='payable' THEN entity_id END debtor
  FROM raw r CROSS JOIN quality q WHERE q.errors=0 AND r.period<=p_end
 ), keyed AS MATERIALIZED (
  SELECT c.*,CASE WHEN exception IS NOT NULL THEN 'exceptions' ELSE creditor||':'||debtor END pair_key FROM classified c
 ), balances AS (
  SELECT pair_key,creditor,debtor,
   COALESCE(sum(dr-cr) FILTER(WHERE kind='receivable'),0) receivable,
   COALESCE(sum(cr-dr) FILTER(WHERE kind='payable'),0) payable,
   count(*) FILTER(WHERE kind='receivable') receivable_lines,
   count(*) FILTER(WHERE kind='payable') payable_lines
  FROM keyed WHERE exception IS NULL GROUP BY pair_key,creditor,debtor
 ), pairs AS (
  SELECT pair_key,creditor,debtor,receivable::text receivable,payable::text payable,(receivable-payable)::text difference,
   receivable_lines,payable_lines,
   CASE WHEN receivable<0 OR payable<0 THEN 'abnormal_sign'
        WHEN receivable_lines=0 OR payable_lines=0 THEN 'missing_side'
        WHEN receivable<>payable THEN 'difference'
        WHEN receivable=0 THEN 'zero_net_activity'
        ELSE 'balanced_candidate' END status
  FROM balances
 ), selected AS MATERIALIZED (
  SELECT * FROM keyed WHERE pair_key=p_pair
 ), page AS (
  SELECT * FROM selected ORDER BY period,entity_id,transaction_date,record_id LIMIT p_limit OFFSET p_offset
 )
 SELECT jsonb_build_object('end',p_end,'integrity_errors',q.errors,'inferred_rows',q.inferred,
  'related_rows',(SELECT count(*) FROM keyed),
  'exception_count',(SELECT count(*) FROM keyed WHERE exception IS NOT NULL),
  'pairs',COALESCE((SELECT jsonb_agg(to_jsonb(p) ORDER BY creditor,debtor) FROM pairs p),'[]'::jsonb),
  'selected_pair',p_pair,'detail_count',(SELECT count(*) FROM selected),
  'rows',COALESCE((SELECT jsonb_agg(jsonb_build_object(
    'record_id',record_id,'entity_id',entity_id,'partner',partner,'kind',kind,'exception',exception,'period',period,'date',transaction_date,
    'transaction_id',transaction_id,'code',code,'name',name,'debit',dr::text,'credit',cr::text,'notes',notes,'batch_origin',batch_origin,'batch_number',batch_number
   ) ORDER BY period,entity_id,transaction_date,record_id) FROM page),'[]'::jsonb))
 INTO result FROM quality q;
 RETURN result;
END $$;
REVOKE ALL ON FUNCTION oneledger_draft_private.intercompany_reconciliation(text,text,text,integer,integer)
 FROM PUBLIC,anon,authenticated,service_role,oneledger_api,oneledger_fastapi;
GRANT EXECUTE ON FUNCTION oneledger_draft_private.intercompany_reconciliation(text,text,text,integer,integer) TO oneledger_api;
COMMIT;
