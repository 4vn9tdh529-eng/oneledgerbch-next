-- PROPOSED ONLY: universal batch numbering. Apply after verified JOURNAL_WORKSPACE_PROPOSED.sql.
-- Stop application writers first; rehearse against a disposable backup before UAT or live approval.
-- Existing batch IDs, lines, ledger links, audit events and reversal references are not rewritten.
BEGIN;
SET LOCAL lock_timeout='10s';
DO $$ BEGIN
 IF current_user<>'postgres' THEN RAISE EXCEPTION 'Reviewed postgres owner required'; END IF;
END $$;
LOCK TABLE public.journal_batches, public.import_batches IN ACCESS EXCLUSIVE MODE;
LOCK TABLE public.transactions, public.ledger_links IN SHARE MODE;

-- All previously used positive numbers are reserved permanently, including historical
-- overlaps and orphaned ledger references. One reservation per number, not per old batch.
CREATE TABLE oneledger_draft_private.batch_numbers (
 batch_number integer PRIMARY KEY CHECK(batch_number>0)
);
ALTER TABLE oneledger_draft_private.batch_numbers ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE oneledger_draft_private.batch_numbers
 FROM PUBLIC, anon, authenticated, service_role, oneledger_api, oneledger_fastapi;
INSERT INTO oneledger_draft_private.batch_numbers(batch_number)
 SELECT n FROM (
  SELECT batch_id AS n FROM public.journal_batches
  UNION SELECT batch_id FROM public.import_batches
  UNION SELECT batch_number FROM public.transactions
  UNION SELECT source_batch_id FROM public.ledger_links
 ) prior WHERE n>0;

CREATE SEQUENCE oneledger_draft_private.universal_batch_number_seq AS integer
 MINVALUE 1 MAXVALUE 2147483647 START WITH 1 INCREMENT BY 1 NO CYCLE CACHE 1;
REVOKE ALL ON SEQUENCE oneledger_draft_private.universal_batch_number_seq
 FROM PUBLIC, anon, authenticated, service_role, oneledger_api, oneledger_fastapi;

DO $$
DECLARE j regclass; i regclass; j_high bigint; i_high bigint; high bigint;
BEGIN
 -- Refuse an unexpected schema rather than guessing or resetting a sequence.
 SELECT pg_get_serial_sequence('public.journal_batches','batch_id')::regclass,
        pg_get_serial_sequence('public.import_batches','batch_id')::regclass INTO j,i;
 IF j IS NULL OR i IS NULL OR j=i OR
    (SELECT count(*) FROM pg_attribute WHERE attrelid IN ('public.journal_batches'::regclass,'public.import_batches'::regclass)
       AND attname='batch_id' AND attidentity IN ('a','d') AND NOT attisdropped)<>2 THEN
  RAISE EXCEPTION 'Expected two independent identity columns; inspect schema';
 END IF;
 EXECUTE format('SELECT last_value FROM %s',j) INTO j_high;
 EXECUTE format('SELECT last_value FROM %s',i) INTO i_high;
 SELECT greatest(COALESCE(max(batch_number),0),j_high,i_high,0) INTO high
 FROM oneledger_draft_private.batch_numbers;
 IF high>=2147483647 THEN RAISE EXCEPTION 'Batch ID range exhausted; bigint migration required'; END IF;
 -- RESTART is transactional. Preserve the old sequences' high-water marks, including gaps.
 EXECUTE format('ALTER SEQUENCE oneledger_draft_private.universal_batch_number_seq RESTART WITH %s',high+1);
END $$;

-- Both existing insert workflows omit batch_id and RETURNING batch_id. A shared
-- DEFAULT is backward-compatible with those SQL functions, including reversals.
ALTER TABLE public.journal_batches ALTER COLUMN batch_id DROP IDENTITY;
ALTER TABLE public.import_batches ALTER COLUMN batch_id DROP IDENTITY;
ALTER TABLE public.journal_batches ALTER COLUMN batch_id
 SET DEFAULT nextval('oneledger_draft_private.universal_batch_number_seq'::regclass);
ALTER TABLE public.import_batches ALTER COLUMN batch_id
 SET DEFAULT nextval('oneledger_draft_private.universal_batch_number_seq'::regclass);

-- Separate PKs alone cannot detect an explicit cross-table duplicate. The common
-- reservation PK serializes claims safely across concurrent writers and prevents
-- reuse after removal. Existing privileged workflow functions retain their own
-- authorization; the trigger is invoker-security, not a new callable writer.
CREATE FUNCTION oneledger_draft_private.reserve_batch_number()
RETURNS trigger LANGUAGE plpgsql SECURITY INVOKER SET search_path=pg_catalog AS $$
BEGIN
 IF TG_OP='UPDATE' THEN
  IF NEW.batch_id IS DISTINCT FROM OLD.batch_id THEN
   RAISE EXCEPTION 'Batch number is immutable' USING ERRCODE='23514';
  END IF;
  RETURN NEW;
 END IF;
 IF NEW.batch_id IS NULL OR NEW.batch_id<=0 THEN
  RAISE EXCEPTION 'Invalid batch number' USING ERRCODE='23514';
 END IF;
 INSERT INTO oneledger_draft_private.batch_numbers(batch_number) VALUES(NEW.batch_id);
 RETURN NEW;
END $$;
REVOKE ALL ON FUNCTION oneledger_draft_private.reserve_batch_number()
 FROM PUBLIC, anon, authenticated, service_role, oneledger_api, oneledger_fastapi;
CREATE TRIGGER universal_batch_number_journal
 BEFORE INSERT OR UPDATE OF batch_id ON public.journal_batches
 FOR EACH ROW EXECUTE FUNCTION oneledger_draft_private.reserve_batch_number();
CREATE TRIGGER universal_batch_number_import
 BEFORE INSERT OR UPDATE OF batch_id ON public.import_batches
 FOR EACH ROW EXECUTE FUNCTION oneledger_draft_private.reserve_batch_number();
COMMIT;
