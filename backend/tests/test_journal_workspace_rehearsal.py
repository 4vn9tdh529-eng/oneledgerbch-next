"""Opt-in journal workspace test; never point at live or UAT databases."""
import os
import unittest
from decimal import Decimal
from uuid import uuid4
from app.import_validation import ApprovedMapping,validate_csv

URL=os.getenv('ONELEDGER_JOURNAL_WORKSPACE_TEST_URL')
ENTITY='509004'
MONTH='2098-10'
HEADER='transaction_id,subsidiary_id,account_code,debit_amount,credit_amount,notes,transaction_date,intercompany_flag,counterparty_id\n'

@unittest.skipUnless(URL,'Requires disposable journal workspace database')
class JournalWorkspaceRehearsal(unittest.TestCase):
    def test_unified_search_and_corrected_source(self):
        import psycopg
        from psycopg.conninfo import conninfo_to_dict
        from psycopg.types.json import Jsonb
        cfg=conninfo_to_dict(URL)
        self.assertEqual(cfg.get('dbname'),'oneledger_journal_workspace_test')
        self.assertEqual(cfg.get('user'),'postgres')
        self.assertTrue(cfg.get('host','').startswith('/'))
        self.assertNotIn(',',cfg['host'])
        self.assertNotIn('hostaddr',cfg)
        with psycopg.connect(URL,autocommit=True) as c:
            self.assertEqual(c.execute('SELECT inet_server_addr(),current_database(),current_user').fetchone(),(None,'oneledger_journal_workspace_test','postgres'))
            with c.transaction(force_rollback=True):
                tag=uuid4().hex[:12]
                maker='jw_maker_'+tag
                outsider='jw_outside_'+tag
                viewer='jw_viewer_'+tag
                for actor,role in ((maker,'admin'),(outsider,'accountant'),(viewer,'viewer')):
                    c.execute("INSERT INTO public.users(username,salt,password_hash,role,status) VALUES(%s,%s,%s,%s,'approved')",(actor,b'fixture salt 123',b'fixture not real login',role))
                c.execute("""INSERT INTO public.entity_access(username,entity_id,granted_by,granted_at)
                    VALUES(%s,%s,%s,CURRENT_TIMESTAMP::text),(%s,%s,%s,CURRENT_TIMESTAMP::text)""",
                    (outsider,'509024',maker,viewer,ENTITY,maker))
                tier=c.execute('SELECT erp_tier FROM public.subsidiaries WHERE subsidiary_id=%s',(ENTITY,)).fetchone()[0]
                mapping={}
                for source,dest,rev,active,ic in c.execute("""SELECT m.source_code,m.corporate_code,m.revision,a.active,a.phase5_intercompany
                    FROM public.tier_account_mappings m JOIN public.corporate_accounts a ON a.account_code=m.corporate_code
                    WHERE m.tier=%s AND m.revision>0 AND m.approved_by IS NOT NULL AND m.approved_at IS NOT NULL""",(tier,)):
                    mapping[source]=ApprovedMapping(dest,rev,active==1,ic)
                cash=next(k for k,v in mapping.items() if v.corporate_code=='10100')
                rev=next(k for k,v in mapping.items() if v.corporate_code=='40100')
                tx='TX-'+tag
                def snap(amount):
                    raw=(HEADER+f'{tx},{ENTITY},{cash},{amount},,cash,{MONTH}-01,0,\n{tx},{ENTITY},{rev},,{amount},revenue,{MONTH}-01,0,\n').encode()
                    data=validate_csv(raw,entity=ENTITY,month=MONTH,registry=frozenset({ENTITY}),mappings=mapping)
                    data['erp_tier']=tier
                    return raw,data
                def call(fn,*args,schema='oneledger_import_private'):
                    with c.transaction():
                        c.execute('SET LOCAL ROLE oneledger_fastapi')
                        value=c.execute('SELECT '+schema+'.'+fn+'('+','.join(['%s']*len(args))+')',args).fetchone()[0]
                        c.execute('RESET ROLE')
                        return value
                def query(actor,entity=None,batch=None,creator=None,period=None,status=None,transaction=None,edit=False):
                    return call('search_journals',actor,entity,batch,creator,period,status,transaction,edit,0,10,schema='oneledger_draft_private')
                def lookup(actor,kind,batch,entity=ENTITY):
                    return call('journal_lookup',actor,entity,kind,batch,schema='oneledger_draft_private')
                raw,original=snap('10.01')
                staged=call('stage',maker,ENTITY,MONTH,'original.csv',raw,Jsonb(original))
                batch=staged['batch_id']
                manual=call('save_draft_rows',maker,ENTITY,uuid4(),0,MONTH,'Manual fixture',Jsonb([
                    {'account':'10100','debit':'1.00','credit':'','date':MONTH+'-01','notes':'cash','partner_entity':None},
                    {'account':'40100','debit':'','credit':'1.00','date':MONTH+'-01','notes':'revenue','partner_entity':None}
                ]),False,schema='oneledger_draft_private')
                self.assertEqual(query(maker,creator=maker,period=MONTH,edit=True)['total'],2)
                self.assertEqual(query(maker,transaction=tx)['batches'][0]['batch_id'],batch)
                self.assertEqual(query(outsider,creator=maker)['total'],0)
                self.assertEqual(query(viewer,creator=maker)['total'],0)
                self.assertEqual(len(lookup(maker,'journal',manual['batch_id'])['rows']),2)
                with c.transaction(force_rollback=True):
                    c.execute("UPDATE public.journal_batches SET status='posted' WHERE batch_id=%s",(manual['batch_id'],))
                    c.execute("UPDATE public.import_batches SET status='posted' WHERE batch_id=%s",(batch,))
                    self.assertEqual(query(viewer,creator=maker,status='posted')['total'],0)
                with self.assertRaises(psycopg.Error):
                    lookup(outsider,'import',batch)
                with self.assertRaises(psycopg.Error):
                    lookup(viewer,'import',batch)
                before=lookup(maker,'import',batch)
                group=before['groups'][0]
                _,updated=snap('15.02')
                corrected=call('correct_group',maker,ENTITY,batch,group['group_no'],group['revision'],Jsonb(updated),'Correct amount')
                self.assertEqual(corrected['status'],'draft')
                after=lookup(maker,'import',batch)
                self.assertEqual(after['revision'],before['revision']+1)
                self.assertEqual(after['groups'][0]['rows'][0]['raw']['debit_amount'],'15.02')
                self.assertEqual(c.execute('SELECT raw_file FROM oneledger_import_private.stages WHERE batch_id=%s',(batch,)).fetchone()[0],raw)
                with self.assertRaises(psycopg.Error) as stale:
                    call('act',maker,ENTITY,batch,before['revision'],'request_post','',None)
                self.assertEqual(stale.exception.sqlstate,'OL409')
                call('stage',maker,ENTITY,MONTH,'same.csv',raw,Jsonb(original))
                after=lookup(maker,'import',batch)
                self.assertEqual(after['groups'][0]['rows'][0]['raw']['debit_amount'],'15.02')
                call('act',maker,ENTITY,batch,after['revision'],'request_post','',None)
                self.assertEqual(query(maker,creator=maker,period=MONTH,edit=True)['total'],1)
                self.assertEqual(query(viewer,creator=maker,transaction=tx)['total'],1)
                posted=lookup(viewer,'import',batch)
                self.assertNotIn('groups',posted)
                self.assertEqual(len(posted['rows']),2)
                owner_detail=lookup(maker,'import',batch)
                self.assertEqual(len(owner_detail['groups']),1)
                self.assertEqual([line['id'] for line in owner_detail['rows']],
                                 [line['id'] for line in posted['rows']])
                with self.assertRaises(psycopg.Error):
                    call('correct_group',maker,ENTITY,batch,group['group_no'],after['groups'][0]['revision'],Jsonb(updated),'Forbidden change')
                debit,credit=c.execute("SELECT sum(debit_amount),sum(credit_amount) FROM public.transactions WHERE subsidiary_id=%s AND batch_origin='import' AND batch_number=%s",(ENTITY,batch)).fetchone()
                self.assertEqual(debit,Decimal('15.02'))
                self.assertEqual(debit,credit)

                ordinary_tx,ic_tx=tx+'-cash',tx+'-ic'
                ic=next(k for k,v in mapping.items() if v.corporate_code=='10600')
                mixed=(HEADER+
                       f'{ordinary_tx},{ENTITY},{cash},2.00,,cash,{MONTH}-01,0,\n'
                       f'{ordinary_tx},{ENTITY},{rev},,2.00,revenue,{MONTH}-01,0,\n'
                       f'{ic_tx},{ENTITY},{ic},3.00,,related,{MONTH}-01,1,509024\n'
                       f'{ic_tx},{ENTITY},{cash},,3.00,cash,{MONTH}-01,0,\n').encode()
                master=validate_csv(mixed,entity=ENTITY,month=MONTH,
                    registry=frozenset({ENTITY,'509024'}),mappings=mapping)
                master['erp_tier']=tier
                pending=call('stage',maker,ENTITY,MONTH,'mixed.csv',mixed,Jsonb(master))
                self.assertTrue(pending['editable'])
                partial=call('act',maker,ENTITY,pending['batch_id'],pending['revision'],'request_post','',None)
                self.assertEqual(partial['status'],'partial')
                replay=call('stage',maker,ENTITY,MONTH,'mixed.csv',mixed,Jsonb(master))
                self.assertEqual(replay['batch_id'],pending['batch_id'])
                self.assertFalse(replay['editable'])
