"""Opt-in SQL/report drill-down rehearsal on a disposable restored Phase 9 database."""
import os
import unittest
from uuid import uuid4
from app.financial_statements import validate,build

URL=os.getenv('ONELEDGER_PHASE9_TEST_URL')
MONTH='2097-01'

@unittest.skipUnless(URL,'Requires disposable Phase 9 database')
class FinancialStatementRehearsal(unittest.TestCase):
    def test_posted_only_and_drilldown(self):
        import psycopg
        from psycopg.conninfo import conninfo_to_dict
        from psycopg.types.json import Jsonb
        cfg=conninfo_to_dict(URL)
        self.assertEqual(cfg.get('dbname'),'oneledger_phase9_test')
        self.assertEqual(cfg.get('user'),'postgres')
        self.assertTrue(cfg.get('host','').startswith('/'))
        self.assertNotIn(',',cfg['host']);self.assertNotIn('hostaddr',cfg)
        with psycopg.connect(URL,autocommit=True) as c:
            self.assertEqual(c.execute('SELECT inet_server_addr(),current_database(),current_user').fetchone(),(None,'oneledger_phase9_test','postgres'))
            with c.transaction(force_rollback=True):
                row=c.execute("""SELECT s.subsidiary_id FROM public.subsidiaries s
                   WHERE s.subsidiary_id ~ '^5090(0[1-9]|[1-4][0-9]|50)$'
                   AND NOT EXISTS(SELECT 1 FROM public.transactions t WHERE t.subsidiary_id=s.subsidiary_id)
                   ORDER BY s.subsidiary_id LIMIT 1""").fetchone()
                self.assertIsNotNone(row,'Use an unused operating entity on the isolated fixture copy')
                entity=row[0];tag=uuid4().hex[:12]
                actor='p9_maker_'+tag;viewer='p9_viewer_'+tag;outsider='p9_out_'+tag
                for name,role in ((actor,'admin'),(viewer,'viewer'),(outsider,'accountant')):
                    c.execute("INSERT INTO public.users(username,salt,password_hash,role,status) VALUES(%s,%s,%s,%s,'approved')",(name,b'fixture salt 123',b'fixture not real login',role))
                c.execute("""INSERT INTO public.entity_access(username,entity_id,granted_by,granted_at)
                    VALUES(%s,%s,%s,CURRENT_TIMESTAMP::text)""",(viewer,entity,actor))
                def call(fn,*args):
                    with c.transaction():
                        c.execute('SET LOCAL ROLE oneledger_fastapi')
                        result=c.execute('SELECT oneledger_draft_private.'+fn+'('+','.join(['%s']*len(args))+')',args).fetchone()[0]
                        c.execute('RESET ROLE')
                        return result
                def save(debit,credit,n,post=True):
                    key=uuid4()
                    lines=Jsonb([{'account':debit,'debit':n,'credit':'','date':MONTH+'-01','notes':'fixture','partner_entity':None},
                      {'account':credit,'debit':'','credit':n,'date':MONTH+'-01','notes':'fixture','partner_entity':None}])
                    saved=call('save_draft_rows',actor,entity,key,0,MONTH,'Statement fixture',lines,False)
                    if post:self.assertEqual(call('workflow',actor,entity,key,saved['revision'],'request_post',None,'')['status'],'posted')
                    return saved
                save('10100','30100','1000.00')
                save('10100','40100','500.00')
                save('50300','10100','100.00')
                save('11100','10100','200.00')
                save('10100','21100','50.00')
                save('10100','40100','999.99',False)
                data=call('financial_data',actor,entity,MONTH)
                def report(kind,mode):
                    a,b=validate(kind,mode,MONTH,None)
                    return build(data,kind,mode,a,b)
                def values(kind,mode,label):
                    r=report(kind,mode);self.assertFalse(r['blocked'])
                    return next(x['values'] for x in r['rows'] if x['label']==label)
                self.assertEqual(values('income','monthly','Net income (posted movement)'),['400.00'])
                self.assertEqual(values('balance','asof','Total assets'),['1450.00'])
                self.assertEqual(values('balance','asof','Total liabilities and equity'),['1450.00'])
                self.assertEqual(values('equity','ytd','Total equity'),['0.00','1400.00','1400.00'])
                self.assertEqual(values('cashflow','monthly','Net operating activities'),['400.00'])
                self.assertEqual(values('cashflow','monthly','Net investing activities'),['-200.00'])
                self.assertEqual(values('cashflow','monthly','Net financing activities'),['1050.00'])
                self.assertEqual(values('cashflow','monthly','Ending cash'),['1250.00'])
                detail=call('financial_detail',actor,entity,MONTH,MONTH,'revenue','account:40100','net',0,10)
                self.assertEqual(detail['total'],1)
                self.assertEqual(detail['credit'],'500.00')
                self.assertEqual(data['quality']['posted_rows'],10)
                local=call('financial_data',viewer,entity,MONTH)
                self.assertEqual(local['mode'],'local')
                self.assertNotIn('account:40100',{a['account_key'] for a in local['accounts']})
                with self.assertRaises(psycopg.Error):call('financial_data',outsider,entity,MONTH)
                with self.assertRaises(psycopg.Error):call('financial_data',actor,'509000',MONTH)
                with self.assertRaises(psycopg.Error):call('financial_detail',outsider,entity,MONTH,MONTH,'revenue','account:40100','net',0,10)
                with self.assertRaises(psycopg.Error):call('statement_rows',entity,'corporate')
