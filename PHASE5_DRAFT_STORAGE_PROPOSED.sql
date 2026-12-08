-- PROPOSED ONLY. Phase 5 draft persistence. Never run against live without separate approval.
-- Review against full owner schema and rehearse on disposable PostgreSQL 17 first.
-- No journal posting, review approval, period mutation, or transaction writes in this increment.
BEGIN;
DO $$ BEGIN IF current_user <> 'postgres' THEN RAISE EXCEPTION 'Run as reviewed postgres owner only'; END IF; END $$;
CREATE SCHEMA oneledger_draft_private AUTHORIZATION postgres;
REVOKE ALL ON SCHEMA oneledger_draft_private FROM PUBLIC, anon, authenticated, service_role;
CREATE TABLE oneledger_draft_private.drafts (
  draft_key uuid PRIMARY KEY,
  batch_id integer NOT NULL UNIQUE REFERENCES public.journal_batches(batch_id) ON DELETE RESTRICT,
  entity_id text NOT NULL REFERENCES public.subsidiaries(subsidiary_id),
  account_mode text NOT NULL CHECK (account_mode IN ('local','corporate')),
  erp_tier integer CHECK (erp_tier BETWEEN 1 AND 4),
  revision integer NOT NULL CHECK (revision > 0),
  CHECK ((account_mode='local' AND erp_tier IS NOT NULL) OR
         (account_mode='corporate' AND erp_tier IS NULL))
);
CREATE TABLE oneledger_draft_private.events (
  draft_key uuid NOT NULL REFERENCES oneledger_draft_private.drafts(draft_key),
  revision integer NOT NULL,
  actor text NOT NULL,
  action text NOT NULL CHECK (action IN ('created','saved','discarded')),
  occurred_at timestamptz NOT NULL DEFAULT statement_timestamp(),
  snapshot jsonb NOT NULL,
  PRIMARY KEY(draft_key,revision)
);
ALTER TABLE oneledger_draft_private.drafts ENABLE ROW LEVEL SECURITY;
ALTER TABLE oneledger_draft_private.events ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON ALL TABLES IN SCHEMA oneledger_draft_private
 FROM PUBLIC, anon, authenticated, service_role, oneledger_api, oneledger_fastapi;

-- Only called within restricted SECURITY DEFINER entrypoints. Actor is provided by
-- the existing server-validated OneLedger session, not a Supabase Auth browser JWT.
-- Recheck current user and permission grant; lock them during draft mutations.
CREATE FUNCTION oneledger_draft_private.scope(p_actor text,p_entity text,p_write boolean)
RETURNS TABLE(account_mode text,erp_tier integer)
LANGUAGE plpgsql SET search_path=pg_catalog AS $$
DECLARE v_role text; v_grant text; v_tier integer;
BEGIN
  IF p_actor IS NULL OR p_entity IS NULL OR p_entity !~ '^(992580|5090(0[1-9]|[1-4][0-9]|50))$' THEN
    RAISE EXCEPTION 'Invalid entity scope' USING ERRCODE='42501';
  END IF;
  IF p_write THEN
    SELECT u.role INTO v_role FROM public.users u WHERE u.username=p_actor AND u.status='approved' FOR SHARE;
  ELSE
    SELECT u.role INTO v_role FROM public.users u WHERE u.username=p_actor AND u.status='approved';
  END IF;
  IF v_role IS NULL OR v_role NOT IN ('admin','accountant','viewer')
     OR (p_write AND v_role NOT IN ('admin','accountant')) THEN
    RAISE EXCEPTION 'Invalid actor scope' USING ERRCODE='42501';
  END IF;
  IF v_role <> 'admin' THEN
    IF p_write THEN
      SELECT a.entity_id INTO v_grant FROM public.entity_access a
       WHERE a.username=p_actor AND a.entity_id IN (p_entity,'992580')
       ORDER BY a.entity_id DESC LIMIT 1 FOR SHARE;
    ELSE
      SELECT a.entity_id INTO v_grant FROM public.entity_access a
       WHERE a.username=p_actor AND a.entity_id IN (p_entity,'992580')
       ORDER BY a.entity_id DESC LIMIT 1;
    END IF;
    IF v_grant IS NULL THEN
      RAISE EXCEPTION 'Invalid entity scope' USING ERRCODE='42501';
    END IF;
  END IF;
  IF p_write THEN
    SELECT s.erp_tier INTO v_tier FROM public.subsidiaries s WHERE s.subsidiary_id=p_entity FOR SHARE;
  ELSE
    SELECT s.erp_tier INTO v_tier FROM public.subsidiaries s WHERE s.subsidiary_id=p_entity;
  END IF;
  IF NOT FOUND THEN RAISE EXCEPTION 'Invalid entity scope' USING ERRCODE='42501'; END IF;
  IF v_role='admin' OR v_grant='992580' THEN
    RETURN QUERY SELECT 'corporate'::text,NULL::integer;
  ELSE
    IF v_tier IS NULL OR v_tier NOT BETWEEN 1 AND 4 THEN
      RAISE EXCEPTION 'ERP tier not configured' USING ERRCODE='22023';
    END IF;
    RETURN QUERY SELECT 'local'::text,v_tier;
  END IF;
END $$;

CREATE FUNCTION oneledger_draft_private.read_drafts(p_actor text,p_entity text,p_key uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE v_mode text; v_tier integer; v_result jsonb;
BEGIN
  SELECT s.account_mode,s.erp_tier INTO v_mode,v_tier FROM oneledger_draft_private.scope(p_actor,p_entity,false) s;
  SELECT COALESCE(jsonb_agg(q.item ORDER BY q.batch_id DESC),'[]'::jsonb) INTO v_result FROM (
    SELECT b.batch_id,jsonb_build_object(
      'draft_key',d.draft_key,'batch_id',b.batch_id,'revision',d.revision,
      'posting_month',b.posting_month,'description',b.description,'modified_at',COALESCE(b.modified_at,b.created_at)
    ) || CASE WHEN p_key IS NOT NULL THEN jsonb_build_object('lines',(
      SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'account',CASE WHEN v_mode='local' THEN COALESCE(l.source_account_code,'') ELSE l.account_code END,
        'debit',l.debit_amount,'credit',l.credit_amount,'notes',l.notes,'date',l.transaction_date
      ) ORDER BY l.line_id),'[]'::jsonb)
      FROM public.journal_lines l WHERE l.batch_id=b.batch_id
    )) ELSE '{}'::jsonb END AS item
    FROM oneledger_draft_private.drafts d JOIN public.journal_batches b USING(batch_id)
    WHERE d.entity_id=p_entity AND d.account_mode=v_mode AND d.erp_tier IS NOT DISTINCT FROM v_tier
      AND b.created_by=p_actor AND b.status='draft' AND b.deleted_at IS NULL
      AND (p_key IS NULL OR d.draft_key=p_key)
    ORDER BY b.batch_id DESC LIMIT 100
  ) q;
  RETURN v_result;
END $$;

CREATE FUNCTION oneledger_draft_private.save_draft(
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
      AND b.created_by=p_actor AND b.status='draft' AND b.deleted_at IS NULL FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Draft not accessible' USING ERRCODE='42501'; END IF;
    IF p_expected<>v_old.revision THEN RAISE EXCEPTION 'Draft changed' USING ERRCODE='OL409'; END IF;
    v_revision:=v_old.revision+1; v_action:='saved';
    -- Only this owned, revision-checked, nonposted new draft is editable.
    DELETE FROM public.journal_lines WHERE batch_id=v_batch;
    UPDATE public.journal_batches SET posting_month=p_month,description=p_description,
      modified_by=p_actor,modified_at=v_when WHERE batch_id=v_batch;
    UPDATE oneledger_draft_private.drafts SET revision=v_revision WHERE draft_key=p_key;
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

CREATE FUNCTION oneledger_draft_private.discard_draft(p_actor text,p_entity text,p_key uuid,p_expected integer)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE v_mode text; v_tier integer; v_old oneledger_draft_private.drafts%ROWTYPE; v_batch integer; v_revision integer;
BEGIN
  SELECT s.account_mode,s.erp_tier INTO v_mode,v_tier FROM oneledger_draft_private.scope(p_actor,p_entity,true) s;
  IF p_key IS NULL OR p_expected IS NULL OR p_expected NOT BETWEEN 1 AND 2147483646 THEN
    RAISE EXCEPTION 'Invalid draft' USING ERRCODE='22023';
  END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended(p_key::text,509005));
  SELECT * INTO v_old FROM oneledger_draft_private.drafts WHERE draft_key=p_key FOR UPDATE;
  IF NOT FOUND OR v_old.entity_id<>p_entity OR v_old.account_mode<>v_mode OR v_old.erp_tier IS DISTINCT FROM v_tier THEN
    RAISE EXCEPTION 'Draft not accessible' USING ERRCODE='42501';
  END IF;
  SELECT b.batch_id INTO v_batch FROM public.journal_batches b WHERE b.batch_id=v_old.batch_id
    AND b.created_by=p_actor AND b.status='draft' AND b.deleted_at IS NULL FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Draft not accessible' USING ERRCODE='42501'; END IF;
  IF p_expected<>v_old.revision THEN RAISE EXCEPTION 'Draft changed' USING ERRCODE='OL409'; END IF;
  v_revision:=v_old.revision+1;
  UPDATE public.journal_batches SET deleted_at=statement_timestamp()::text,deleted_by=p_actor,
    modified_at=statement_timestamp()::text,modified_by=p_actor WHERE batch_id=v_batch;
  UPDATE oneledger_draft_private.drafts SET revision=v_revision WHERE draft_key=p_key;
  INSERT INTO public.journal_audit(batch_id,actor,action,at) VALUES(v_batch,p_actor,'draft_discarded',statement_timestamp()::text);
  INSERT INTO oneledger_draft_private.events(draft_key,revision,actor,action,snapshot)
    VALUES(p_key,v_revision,p_actor,'discarded',jsonb_build_object('previous_revision',v_old.revision));
  RETURN jsonb_build_object('draft_key',p_key,'batch_id',v_batch,'revision',v_revision);
END $$;

-- Only the trusted existing restricted backend may execute these entrypoints.
-- No direct table/sequence privileges or browser access granted.
ALTER FUNCTION oneledger_draft_private.scope(text,text,boolean) OWNER TO postgres;
ALTER FUNCTION oneledger_draft_private.read_drafts(text,text,uuid) OWNER TO postgres;
ALTER FUNCTION oneledger_draft_private.save_draft(text,text,uuid,integer,text,text,jsonb) OWNER TO postgres;
ALTER FUNCTION oneledger_draft_private.discard_draft(text,text,uuid,integer) OWNER TO postgres;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA oneledger_draft_private
 FROM PUBLIC, anon, authenticated, service_role, oneledger_api, oneledger_fastapi;
GRANT USAGE ON SCHEMA oneledger_draft_private TO oneledger_api;
GRANT EXECUTE ON FUNCTION oneledger_draft_private.read_drafts(text,text,uuid),
 oneledger_draft_private.save_draft(text,text,uuid,integer,text,text,jsonb),
 oneledger_draft_private.discard_draft(text,text,uuid,integer) TO oneledger_api;
COMMIT;
