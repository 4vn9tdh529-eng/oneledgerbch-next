-- PROPOSED ONLY: after the draft and workflow migrations, isolated rehearsal first.
BEGIN;
DO $$ BEGIN IF current_user <> 'postgres' THEN RAISE EXCEPTION 'Run as reviewed postgres owner only'; END IF; END $$;
ALTER TABLE public.corporate_accounts ADD COLUMN phase5_revision bigint NOT NULL DEFAULT 1 CHECK(phase5_revision>0);
CREATE TABLE oneledger_draft_private.coa_events(
 account_code text NOT NULL REFERENCES public.corporate_accounts(account_code),
 revision bigint NOT NULL,actor text NOT NULL,occurred_at timestamptz NOT NULL DEFAULT statement_timestamp(),
 before_state jsonb,after_state jsonb NOT NULL,PRIMARY KEY(account_code,revision)
);
ALTER TABLE oneledger_draft_private.coa_events ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON oneledger_draft_private.coa_events FROM PUBLIC,anon,authenticated,service_role,oneledger_api,oneledger_fastapi;
CREATE FUNCTION oneledger_draft_private.coa_admin(p_actor text,p_write boolean)
RETURNS void LANGUAGE plpgsql SET search_path=pg_catalog AS $$
BEGIN
 IF p_write THEN
  PERFORM 1 FROM public.users WHERE username=p_actor AND status='approved' AND role='admin' FOR SHARE;
 ELSE
  PERFORM 1 FROM public.users WHERE username=p_actor AND status='approved' AND role='admin';
 END IF;
 IF NOT FOUND THEN RAISE EXCEPTION 'Administrator required' USING ERRCODE='42501'; END IF;
END $$;
CREATE FUNCTION oneledger_draft_private.coa_list(p_actor text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE result jsonb;
BEGIN
 PERFORM oneledger_draft_private.coa_admin(p_actor,false);
 SELECT COALESCE(jsonb_agg(jsonb_build_object('code',a.account_code,'name',a.account_name,
  'category',a.category,'normal_balance',a.normal_balance,'active',a.active=1,
  'intercompany',a.phase5_intercompany,'revision',a.phase5_revision) ORDER BY a.account_code),'[]'::jsonb)
 INTO result FROM public.corporate_accounts a;
 RETURN result;
END $$;
CREATE FUNCTION oneledger_draft_private.coa_save(p_actor text,p_code text,p_expected bigint,p_name text,
 p_category text,p_normal text,p_active boolean,p_intercompany boolean)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE old public.corporate_accounts%ROWTYPE; fresh public.corporate_accounts%ROWTYPE; before_state jsonb;
BEGIN
 PERFORM oneledger_draft_private.coa_admin(p_actor,true);
 IF p_code IS NULL OR p_code !~ '^[A-Za-z0-9][A-Za-z0-9._-]{0,127}$'
  OR p_name IS NULL OR btrim(p_name)='' OR length(p_name)>200
  OR p_expected IS NULL OR p_expected NOT BETWEEN 0 AND 9007199254740990
  OR p_category IS NULL OR p_category NOT IN ('Assets','Liabilities','Equity','Revenue','Expenses')
  OR p_normal IS NULL OR p_normal NOT IN ('Debit','Credit') OR p_active IS NULL OR p_intercompany IS NULL THEN
  RAISE EXCEPTION 'Invalid corporate account' USING ERRCODE='22023';
 END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(p_code,509006));
 SELECT * INTO old FROM public.corporate_accounts WHERE account_code=p_code FOR UPDATE;
 IF FOUND THEN
  IF p_expected<>old.phase5_revision THEN RAISE EXCEPTION 'Account changed' USING ERRCODE='OL409'; END IF;
  -- Preserve historical classification. Require a new code rather than
  -- changing the category, normal balance or intercompany flag of an existing code.
  IF p_category<>old.category OR p_normal<>old.normal_balance OR p_intercompany<>old.phase5_intercompany THEN
   RAISE EXCEPTION 'Existing account classification is immutable' USING ERRCODE='22023';
  END IF;
  before_state:=to_jsonb(old);
  UPDATE public.corporate_accounts SET account_name=btrim(p_name),active=CASE WHEN p_active THEN 1 ELSE 0 END,
   phase5_revision=phase5_revision+1 WHERE account_code=p_code RETURNING * INTO fresh;
 ELSE
  IF p_expected<>0 THEN RAISE EXCEPTION 'Account changed' USING ERRCODE='OL409'; END IF;
  INSERT INTO public.corporate_accounts(account_code,account_name,category,normal_balance,active,phase5_intercompany)
   VALUES(p_code,btrim(p_name),p_category,p_normal,CASE WHEN p_active THEN 1 ELSE 0 END,p_intercompany)
   RETURNING * INTO fresh;
 END IF;
 INSERT INTO oneledger_draft_private.coa_events(account_code,revision,actor,before_state,after_state)
  VALUES(p_code,fresh.phase5_revision,p_actor,before_state,to_jsonb(fresh));
 RETURN jsonb_build_object('code',fresh.account_code,'revision',fresh.phase5_revision);
END $$;
REVOKE ALL ON FUNCTION oneledger_draft_private.coa_admin(text,boolean),
 oneledger_draft_private.coa_list(text),oneledger_draft_private.coa_save(text,text,bigint,text,text,text,boolean,boolean)
 FROM PUBLIC,anon,authenticated,service_role,oneledger_api,oneledger_fastapi;
GRANT EXECUTE ON FUNCTION oneledger_draft_private.coa_list(text),
 oneledger_draft_private.coa_save(text,text,bigint,text,text,text,boolean,boolean) TO oneledger_api;
COMMIT;
