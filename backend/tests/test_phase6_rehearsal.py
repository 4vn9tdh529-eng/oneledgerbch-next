"""Opt-in integration rehearsal, only after the complete revised Phase 6 migrations.
Run on a disposable, socket-only clone named oneledger_phase6_test, never UAT/live.
Fixtures are rolled back. The role used is the real restricted FastAPI role.
"""
import os
import unittest
from uuid import uuid4

from app.import_validation import ApprovedMapping, validate_csv

URL=os.getenv('ONELEDGER_PHASE6_TEST_URL')
ENTITY='509004'
PARTNER='509024'
MONTH='2098-11'
HEADER='transaction_id,subsidiary_id,account_code,debit_amount,credit_amount,notes,transaction_date,intercompany_flag,counterparty_id\n'

@unittest.skipUnless(URL,'Requires disposable migrated Phase 6 database')
class Phase6Rehearsal(unittest.TestCase):
    def test_mixed_import_duplicate_scope_and_reversal(self):
        import psycopg
        from psycopg.conninfo import conninfo_to_dict
        from psycopg.types.json import Jsonb
        cfg=conninfo_to_dict(URL)
        self.assertEqual(cfg.get('dbname'),'oneledger_phase6_test')
        self.assertEqual(cfg.get('user'),'postgres')
        self.assertTrue(cfg.get('host','').startswith('/'))
        self.assertNotIn(',',cfg['host'])
        self.assertNotIn('hostaddr',cfg)
        with psycopg.connect(URL,autocommit=True) as c:
            self.assertEqual(c.execute('SELECT inet_server_addr(),current_database(),current_user').fetchone(),(None,'oneledger_phase6_test','postgres'))
            with c.transaction(force_rollback=True):
                tag=uuid4().hex[:12]
                maker='p6maker_'+tag
                reviewer='p6reviewer_'+tag
                for actor in (maker,reviewer):
                    c.execute("INSERT INTO public.users(username,salt,password_hash,role,status) VALUES(%s,%s,%s,'admin','approved')",(actor,b'fixture salt 123',b'fixture not real login'))
                tier=c.execute('SELECT erp_tier FROM public.subsidiaries WHERE subsidiary_id=%s',(ENTITY,)).fetchone()[0]
                mapping={}
                for source,dest,revision,active,ic in c.execute("""SELECT m.source_code,m.corporate_code,m.revision,a.active,a.phase5_intercompany
                    FROM public.tier_account_mappings m JOIN public.corporate_accounts a ON a.account_code=m.corporate_code
                    WHERE m.tier=%s AND m.revision>0 AND m.approved_by IS NOT NULL AND m.approved_at IS NOT NULL""",(tier,)):
                    mapping[source]=ApprovedMapping(dest,revision,active==1,ic)
                cash=next(k for k,v in mapping.items() if v.corporate_code=='10100')
                revenue=next(k for k,v in mapping.items() if v.corporate_code=='40100')
                ic=next(k for k,v in mapping.items() if v.corporate_code=='10600')
                tx1,tx2,tx3=(tag+'-'+str(i) for i in (1,2,3))
                lines=[
                    f'{tx1},{ENTITY},{cash},10.01,,ordinary,{MONTH}-01,0,',
                    f'{tx1},{ENTITY},{revenue},,10.01,ordinary,{MONTH}-01,0,',
                    f'{tx2},{ENTITY},{ic},20.02,,related,{MONTH}-01,1,V-024',
                    f'{tx2},{ENTITY},{cash},,20.02,ordinary offset,{MONTH}-01,0,',
                    f'{tx3},{ENTITY},unknown,30.03,,blocked,{MONTH}-01,0,',
                    f'{tx3},{ENTITY},{cash},,30.03,blocked,{MONTH}-01,0,',
                ]
                def call(fn,*args,schema='oneledger_import_private'):
                    with c.transaction():
                        c.execute('SET LOCAL ROLE oneledger_fastapi')
                        result=c.execute('SELECT '+schema+'.'+fn+'('+','.join(['%s']*len(args))+')',args).fetchone()[0]
                        c.execute('RESET ROLE')
                        return result
                def save(body,filename='fixture.csv'):
                    raw=(HEADER+'\n'.join(body)+'\n').encode()
                    snap=validate_csv(raw,entity=ENTITY,month=MONTH,registry=frozenset({ENTITY,PARTNER}),mappings=mapping,partner_aliases={'V-024':PARTNER})
                    snap['erp_tier']=tier
                    return call('stage',maker,ENTITY,MONTH,filename,raw,Jsonb(snap))
                def action(batch,revision,kind,actor=maker,group=None):
                    return call('act',actor,ENTITY,batch,revision,kind,'Fixture review',group)
                def detail(batch):
                    return call('read_batches',maker,ENTITY,batch,0)[0]
                def ledger(batch):
                    return c.execute("""SELECT transaction_id,intercompany_flag,phase5_counterparty,count(*)
                       FROM public.transactions WHERE subsidiary_id=%s AND batch_origin='import' AND batch_number=%s
                       GROUP BY 1,2,3 ORDER BY 1,2""",(ENTITY,batch)).fetchall()
                before=call('review_count',reviewer)
                staged=save(lines)
                batch=staged['batch_id']
                revalidated=save(lines,'renamed.csv')
                self.assertEqual(revalidated['batch_id'],batch)
                self.assertGreater(revalidated['revision'],staged['revision'])
                self.assertEqual(ledger(batch),[])
                with self.assertRaises(psycopg.Error) as stale:
                    action(batch,staged['revision'],'request_post')
                self.assertEqual(stale.exception.sqlstate,'OL409')
                self.assertEqual(ledger(batch),[])
                self.assertEqual(action(batch,revalidated['revision'],'request_post')['status'],'partial')
                self.assertEqual(ledger(batch),[(tx1,0,None,2)])
                groups={g['transaction_id']:g for g in detail(batch)['groups']}
                self.assertEqual([groups[x]['status'] for x in (tx1,tx2,tx3)],['posted','pending_review','blocked'])
                self.assertEqual(call('review_count',reviewer),before+1)
                g=groups[tx2]
                with self.assertRaises(psycopg.Error) as denied:
                    action(batch,g['revision'],'approve',maker,g['group_no'])
                self.assertEqual(denied.exception.sqlstate,'42501')
                action(batch,g['revision'],'approve',reviewer,g['group_no'])
                g=next(x for x in detail(batch)['groups'] if x['transaction_id']==tx2)
                with self.assertRaises(psycopg.Error) as denied:
                    action(batch,g['revision'],'post',maker,g['group_no'])
                self.assertEqual(denied.exception.sqlstate,'42501')
                action(batch,g['revision'],'post',reviewer,g['group_no'])
                self.assertEqual(ledger(batch),[(tx1,0,None,2),(tx2,0,None,1),(tx2,1,PARTNER,1)])
                self.assertEqual(call('source_batch',reviewer,ENTITY,batch,0)['total_rows'],4)
                duplicate=save(list(reversed(lines[:2])),'reordered.csv')
                self.assertEqual(detail(duplicate['batch_id'])['groups'][0]['status'],'blocked')
                self.assertEqual(ledger(duplicate['batch_id']),[])
                key=uuid4()
                reversal=call('create_reversal',reviewer,ENTITY,batch,tx1,key,MONTH+'-02')
                self.assertEqual(call('workflow',reviewer,ENTITY,key,reversal['revision'],'request_post',None,'Fixture reversal',schema='oneledger_draft_private')['status'],'posted')
                rows=c.execute("""SELECT t.debit_amount,t.credit_amount,t.source_account_code,o.credit_amount,o.debit_amount,o.source_account_code
                     FROM public.transactions t JOIN public.transactions o ON o.record_id=t.phase5_reverses_record_id
                     WHERE t.batch_origin='journal' AND t.batch_number=%s ORDER BY t.record_id""",(reversal['batch_id'],)).fetchall()
                self.assertEqual(len(rows),2)
                self.assertTrue(all(r[:3]==r[3:] for r in rows))
                with self.assertRaises(psycopg.Error) as denied:
                    call('create_reversal',reviewer,ENTITY,batch,tx1,uuid4(),MONTH+'-03')
                self.assertEqual(denied.exception.sqlstate,'OL409')
