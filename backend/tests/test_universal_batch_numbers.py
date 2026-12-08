"""Opt-in universal numbering rehearsal. Never use UAT or live.
Fixtures are rolled back; sequence gaps are expected even on rollback.
"""
import os
import unittest
from uuid import uuid4
from app.import_validation import ApprovedMapping, validate_csv

URL=os.getenv('ONELEDGER_BATCH_NUMBER_TEST_URL')
MONTH='2098-09'
ENTITY='509004'
HEADER='transaction_id,subsidiary_id,account_code,debit_amount,credit_amount,notes,transaction_date,intercompany_flag,counterparty_id\n'

@unittest.skipUnless(URL,'Requires disposable migrated batch numbering database')
class UniversalBatchNumbers(unittest.TestCase):
    def test_workflow_sequence_and_reservations(self):
        import psycopg
        from psycopg.conninfo import conninfo_to_dict
        from psycopg.types.json import Jsonb
        cfg=conninfo_to_dict(URL)
        self.assertEqual(cfg.get('dbname'),'oneledger_batch_number_test')
        self.assertEqual(cfg.get('user'),'postgres')
        self.assertTrue(cfg.get('host','').startswith('/'))
        self.assertNotIn(',',cfg['host'])
        self.assertNotIn('hostaddr',cfg)
        with psycopg.connect(URL,autocommit=True) as c:
            self.assertEqual(c.execute('SELECT inet_server_addr(),current_database(),current_user').fetchone(),(None,'oneledger_batch_number_test','postgres'))
            with c.transaction(force_rollback=True):
                tag=uuid4().hex[:12]
                maker='bn_maker_'+tag
                c.execute("INSERT INTO public.users(username,salt,password_hash,role,status) VALUES(%s,%s,%s,'admin','approved')",(maker,b'fixture salt 123',b'fixture not real login'))
                previous=c.execute('SELECT coalesce(max(batch_number),0) FROM oneledger_draft_private.batch_numbers').fetchone()[0]
                tier=c.execute('SELECT erp_tier FROM public.subsidiaries WHERE subsidiary_id=%s',(ENTITY,)).fetchone()[0]
                mappings={}
                for source,dest,rev,active,ic in c.execute("""SELECT m.source_code,m.corporate_code,m.revision,a.active,a.phase5_intercompany
                    FROM public.tier_account_mappings m JOIN public.corporate_accounts a ON a.account_code=m.corporate_code
                    WHERE m.tier=%s AND m.revision>0 AND m.approved_by IS NOT NULL AND m.approved_at IS NOT NULL""",(tier,)):
                    mappings[source]=ApprovedMapping(dest,rev,active==1,ic)
                cash=next(k for k,v in mappings.items() if v.corporate_code=='10100')
                revenue=next(k for k,v in mappings.items() if v.corporate_code=='40100')
                def call(schema,fn,*args):
                    with c.transaction():
                        c.execute('SET LOCAL ROLE oneledger_fastapi')
                        value=c.execute('SELECT '+schema+'.'+fn+'('+','.join(['%s']*len(args))+')',args).fetchone()[0]
                        c.execute('RESET ROLE')
                        return value
                draft_schema='oneledger_draft_private'
                import_schema='oneledger_import_private'
                key=uuid4()
                lines=Jsonb([
                    {'account':'10100','debit':'1.00','credit':'','date':MONTH+'-01','notes':'cash','partner_entity':None},
                    {'account':'40100','debit':'','credit':'1.00','date':MONTH+'-01','notes':'revenue','partner_entity':None}
                ])
                manual=call(draft_schema,'save_draft_rows',maker,ENTITY,key,0,MONTH,'Numbering fixture',lines,False)
                first=manual['batch_id']
                tx='BN-'+tag
                raw=(HEADER+f'{tx},{ENTITY},{cash},2.02,,cash,{MONTH}-01,0,\n{tx},{ENTITY},{revenue},,2.02,revenue,{MONTH}-01,0,\n').encode()
                snap=validate_csv(raw,entity=ENTITY,month=MONTH,registry=frozenset({ENTITY}),mappings=mappings)
                snap['erp_tier']=tier
                imported=call(import_schema,'stage',maker,ENTITY,MONTH,'numbering.csv',raw,Jsonb(snap))
                second=imported['batch_id']
                replay=call(import_schema,'stage',maker,ENTITY,MONTH,'renamed.csv',raw,Jsonb(snap))
                self.assertEqual(replay['batch_id'],second)
                edited=call(draft_schema,'save_draft_rows',maker,ENTITY,key,manual['revision'],MONTH,'Numbering fixture edited',lines,False)
                self.assertEqual(edited['batch_id'],first)
                current=call(import_schema,'read_batches',maker,ENTITY,second,0)[0]
                self.assertEqual(call(import_schema,'act',maker,ENTITY,second,current['revision'],'request_post','',None)['status'],'posted')
                reversal=call(import_schema,'create_reversal',maker,ENTITY,second,tx,uuid4(),MONTH+'-02')
                third=reversal['batch_id']
                self.assertTrue(previous<first<second<third)
                for number,kind in ((first,'journal'),(second,'import'),(third,'journal')):
                    rows=call(draft_schema,'search_journals',maker,None,number,None,None,None,None,False,0,10)
                    self.assertEqual(rows['total'],1)
                    self.assertEqual(rows['batches'][0]['kind'],kind)
                # Explicit attempts at cross-table duplicates fail even as owner.
                with self.assertRaises(psycopg.errors.UniqueViolation),c.transaction():
                    c.execute("""INSERT INTO public.journal_batches(batch_id,posting_month,description,status,created_by,created_at)
                       VALUES(%s,%s,'Duplicate fixture','draft',%s,statement_timestamp()::text)""",(second,MONTH,maker))
                with self.assertRaises(psycopg.errors.CheckViolation),c.transaction():
                    c.execute('UPDATE public.journal_batches SET batch_id=batch_id+100 WHERE batch_id=%s',(first,))
                for role in ('anon','authenticated','service_role','oneledger_api','oneledger_fastapi'):
                    self.assertEqual(c.execute("SELECT has_sequence_privilege(%s,'oneledger_draft_private.universal_batch_number_seq','USAGE'),has_table_privilege(%s,'oneledger_draft_private.batch_numbers','INSERT')",(role,role)).fetchone(),(False,False))
                self.assertEqual(c.execute('SELECT count(*) FROM oneledger_draft_private.batch_numbers WHERE batch_number=ANY(%s)',([first,second,third],)).fetchone()[0],3)
