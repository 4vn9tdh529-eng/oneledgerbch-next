"""Opt-in regression of partner controls after all Phase 5 migrations.
Only run on a disposable socket-only database named oneledger_phase5_partner_test.
All fixture writes are rolled back (identity sequence gaps are harmless in this copy).
"""
import os
import unittest
from uuid import uuid4

URL=os.getenv('ONELEDGER_PHASE5_PARTNER_TEST_URL')
ENTITY='509004'
PARTNER='509024'
MONTH='2098-12'
SCHEMA='oneledger_draft_private'

@unittest.skipUnless(URL,'Requires disposable migrated partner test database')
class PartnerControls(unittest.TestCase):
    def test_missing_partner_and_legacy_submit(self):
        import psycopg
        from psycopg.conninfo import conninfo_to_dict
        from psycopg.types.json import Jsonb
        cfg=conninfo_to_dict(URL)
        self.assertEqual(cfg.get('dbname'),'oneledger_phase5_partner_test')
        self.assertEqual(cfg.get('user'),'postgres')
        self.assertTrue(cfg.get('host','').startswith('/'))
        self.assertNotIn(',',cfg['host'])
        self.assertNotIn('hostaddr',cfg)
        with psycopg.connect(URL,autocommit=True) as c:
            self.assertEqual(c.execute('SELECT inet_server_addr(),current_database(),current_user').fetchone(),(None,'oneledger_phase5_partner_test','postgres'))
            with c.transaction(force_rollback=True):
                suffix=uuid4().hex[:12]
                maker='p5maker_'+suffix
                reviewer='p5reviewer_'+suffix
                for user in (maker,reviewer):
                    c.execute("INSERT INTO public.users(username,salt,password_hash,role,status) VALUES(%s,%s,%s,'admin','approved')",(user,b'fixture salt 123',b'fixture not a real login'))
                codes=c.execute("""SELECT account_code FROM public.corporate_accounts
                   WHERE account_code IN ('10100','40100') AND active=1 AND NOT phase5_intercompany ORDER BY account_code""").fetchall()
                self.assertEqual(codes,[('10100',),('40100',)])
                lines=Jsonb([dict(account='10100',debit='10.01',credit='',date=MONTH+'-01',notes='fixture'),
                             dict(account='40100',debit='',credit='10.01',date=MONTH+'-01',notes='fixture')])
                def call(name,*args):
                    with c.transaction():
                        c.execute('SET LOCAL ROLE oneledger_fastapi')
                        result=c.execute('SELECT '+SCHEMA+'.'+name+'('+','.join(['%s']*len(args))+')',args).fetchone()[0]
                        c.execute('RESET ROLE')
                        return result
                def act(actor,key,rev,action,partner=None):
                    return call('workflow',actor,ENTITY,key,rev,action,partner,'Fixture verification')
                def deny(state,*args):
                    with self.assertRaises(psycopg.Error) as caught:
                        act(*args)
                    self.assertEqual(caught.exception.sqlstate,state)
                def save(key,flag,partner):
                    return call('save_draft_partner',maker,ENTITY,key,0,MONTH,'Fixture',lines,flag,partner)['batch_id']
                def state(batch):
                    return c.execute("""SELECT b.status,
                      (SELECT count(*) FROM public.transactions t WHERE t.batch_origin='journal' AND t.batch_number=b.batch_id),
                      (SELECT count(*) FROM public.ledger_links l WHERE l.source_type='journal' AND l.source_batch_id=b.batch_id)
                      FROM public.journal_batches b WHERE b.batch_id=%s""",(batch,)).fetchone()
                def posted(batch):
                    self.assertEqual(state(batch),('posted',2,2))
                    self.assertEqual(c.execute("""SELECT DISTINCT intercompany_flag,phase5_counterparty,posted_by FROM public.transactions
                      WHERE batch_origin='journal' AND batch_number=%s""",(batch,)).fetchall(),[(1,PARTNER,reviewer)])
                key=uuid4()
                batch=save(key,True,None)
                self.assertEqual(act(maker,key,1,'request_post')['review_reason'],'counterparty_required')
                deny('OL422',reviewer,key,2,'approve')
                self.assertEqual(state(batch),('pending_review',0,0))
                self.assertEqual(c.execute('SELECT revision FROM oneledger_draft_private.drafts WHERE draft_key=%s',(key,)).fetchone()[0],2)
                # Simulate an erroneously approved record on the disposable copy.
                # Posting must independently enforce the saved manual flag.
                c.execute("UPDATE public.journal_batches SET status='approved' WHERE batch_id=%s",(batch,))
                c.execute("UPDATE oneledger_draft_private.drafts SET reviewed_by=%s WHERE draft_key=%s",(reviewer,key))
                deny('OL422',reviewer,key,2,'post')
                self.assertEqual(state(batch),('approved',0,0))
                c.execute("UPDATE public.journal_batches SET status='pending_review' WHERE batch_id=%s",(batch,))
                c.execute("UPDATE oneledger_draft_private.drafts SET reviewed_by=NULL WHERE draft_key=%s",(key,))
                self.assertEqual(act(reviewer,key,2,'identify_partner',PARTNER)['revision'],3)
                self.assertEqual(act(reviewer,key,3,'approve')['status'],'approved')
                deny('42501',maker,key,4,'post')
                self.assertEqual(state(batch),('approved',0,0))
                self.assertEqual(act(reviewer,key,4,'post')['status'],'posted')
                posted(batch)
                # Both manual flag settings must be protected if a saved partner exists.
                for flag in (True,False):
                    key=uuid4()
                    batch=save(key,flag,PARTNER)
                    self.assertEqual(act(maker,key,1,'submit',PARTNER)['status'],'pending_review')
                    self.assertEqual(c.execute('SELECT requested_from_revision FROM oneledger_draft_private.drafts WHERE draft_key=%s',(key,)).fetchone()[0],1)
                    self.assertEqual(act(reviewer,key,2,'approve')['status'],'approved')
                    deny('42501',maker,key,3,'post')
                    # Previously submitted partner-aware rows may lack request marker.
                    c.execute('UPDATE oneledger_draft_private.drafts SET requested_from_revision=NULL WHERE draft_key=%s',(key,))
                    deny('42501',maker,key,3,'post')
                    deny('22023',maker,key,3,'reopen')
                    self.assertEqual(state(batch),('approved',0,0))
                    self.assertEqual(act(reviewer,key,3,'post')['status'],'posted')
                    posted(batch)
