"""Opt-in Phase 5 rehearsal on a disposable, restored socket-only Alpha 1 database.

Never use a live DSN. This creates synthetic accounting rows in the test database.
Run only on a fresh restore named oneledger_phase5 as postgres. Do not reuse
the database after a run; restore again. No remote connection is permitted.
"""
import os
import unittest
from collections import Counter
from concurrent.futures import ThreadPoolExecutor
from decimal import Decimal
from pathlib import Path
from uuid import uuid4

ROOT=Path(__file__).resolve().parents[2]
OWNER_URL=os.getenv('ONELEDGER_PHASE5_REHEARSAL_URL')
SCHEMA='oneledger_draft_private'
MONTH='2099-12'
DATE=MONTH+'-01'
ENTITY='509004'
COUNTERPARTY='509024'


@unittest.skipUnless(OWNER_URL,'Requires disposable socket-only Alpha 1 database restore')
class Phase5Rehearsal(unittest.TestCase):
    def test_workflow_and_rollback(self):
        import psycopg
        from psycopg import sql
        from psycopg.conninfo import conninfo_to_dict
        from psycopg.types.json import Jsonb

        settings=conninfo_to_dict(OWNER_URL)
        self.assertEqual(settings.get('dbname'),'oneledger_phase5')
        self.assertEqual(settings.get('user'),'postgres')
        self.assertNotIn('hostaddr',settings)
        self.assertTrue(settings.get('host','').startswith('/'))
        self.assertNotIn(',',settings['host'])
        with psycopg.connect(OWNER_URL,autocommit=True) as owner:
            self.assertEqual(owner.execute('SELECT inet_server_addr(),current_database(),current_user').fetchone(),
                             (None,'oneledger_phase5','postgres'))
            self.assertIsNone(owner.execute("SELECT to_regnamespace('oneledger_draft_private')").fetchone()[0])
            tables = owner.execute("""SELECT schemaname, tablename FROM pg_tables
                WHERE schemaname IN ('public', 'oneledger_mapping_private') ORDER BY 1, 2""").fetchall()
            added_columns = {
                ('public', 'transactions'): [
                    'phase5_mapping_revision', 'phase5_counterparty', 'phase5_reverses_record_id',
                ],
                ('public', 'corporate_accounts'): ['phase5_intercompany', 'phase5_revision'],
            }

            def accounting_rows():
                return {
                    table: Counter(row for (row,) in owner.execute(
                        sql.SQL('SELECT (to_jsonb(t) - %s::text[])::text FROM {} AS t').format(
                            sql.Identifier(*table)
                        ),
                        (added_columns.get(table, []),),
                    ))
                    for table in tables
                }

            baseline = accounting_rows()
            for name in ('PHASE5_DRAFT_STORAGE_PROPOSED.sql','PHASE5_WORKFLOW_PROPOSED.sql','PHASE5_COA_PROPOSED.sql'):
                try:
                    owner.execute((ROOT/name).read_text(),prepare=False)
                except psycopg.Error as exc:
                    raise AssertionError(f'{name} failed: {exc}') from exc
            migrated_rows = accounting_rows()
            for table, original in baseline.items():
                self.assertTrue(migrated_rows[table] == original, f'Migration changed rows in {table}')

            for actor,role in [('p5maker','accountant'),('p5reviewer','accountant'),('p5admin','admin'),('p5viewer','viewer'),('p5outsider','accountant')]:
                owner.execute("""INSERT INTO public.users(username,salt,password_hash,role,status)
                    VALUES(%s,%s,%s,%s,'approved')""",(actor,b'fixture salt 123',b'fixture only no real login',role))
            for actor,entity in [('p5maker',ENTITY),('p5reviewer','992580'),('p5viewer',ENTITY),('p5outsider',COUNTERPARTY)]:
                owner.execute("""INSERT INTO public.entity_access(username,entity_id,granted_by,granted_at)
                    VALUES(%s,%s,'p5admin',CURRENT_TIMESTAMP::text)""",(actor,entity))
            tier=owner.execute('SELECT erp_tier FROM public.subsidiaries WHERE subsidiary_id=%s',(ENTITY,)).fetchone()[0]
            self.assertIn(tier,(1,2,3,4))

            def invoke(name,*args,connection=owner):
                # Function names in this harness are fixed literals; never supplied by an API client.
                connection.execute('SET ROLE oneledger_fastapi')
                try:
                    placeholders=','.join(['%s']*len(args))
                    return connection.execute(f'SELECT {SCHEMA}.{name}({placeholders})',args).fetchone()[0]
                finally:
                    connection.execute('RESET ROLE')

            def error(state,fn,*args):
                with self.assertRaises(psycopg.Error) as caught:
                    fn(*args)
                self.assertEqual(caught.exception.sqlstate,state)

            def coa(actor,code,rev,name,cat,normal,active,ic):
                return invoke('coa_save',actor,code,rev,name,cat,normal,active,ic)

            error('42501',coa,'p5maker','P5CASH',0,'Cash','Assets','Debit',True,False)
            coa('p5admin','P5CASH',0,'Fixture cash','Assets','Debit',True,False)
            coa('p5admin','P5REV',0,'Fixture revenue','Revenue','Credit',True,False)
            coa('p5admin','P5IC',0,'Fixture intercompany','Assets','Debit',True,True)
            error('OL409',coa,'p5admin','P5CASH',0,'Cash','Assets','Debit',True,False)
            error('22023',coa,'p5admin','P5CASH',1,'Cash','Revenue','Debit',True,False)
            for code,dest in [('P50001','P5CASH'),('P50002','P5REV'),('P50003','P5IC')]:
                owner.execute("""INSERT INTO public.tier_account_mappings(tier,source_code,corporate_code,changed_by,changed_at,revision,approved_by,approved_at)
                    VALUES(%s,%s,%s,'p5admin',CURRENT_TIMESTAMP::text,1,'p5admin',CURRENT_TIMESTAMP)""",(tier,code,dest))

            def lines(first='P50001',second='P50002',amount='10.01'):
                return Jsonb([dict(account=first,debit=amount,credit='',notes='Fixture',date=DATE),
                              dict(account=second,debit='',credit=amount,notes='Fixture',date=DATE)])

            def save(actor,key,revision,content):
                return invoke('save_draft',actor,ENTITY,key,revision,MONTH,'Fixture journal',content)

            def act(actor,key,revision,action,counterparty=None,comment='Fixture action',connection=owner):
                return invoke('workflow',actor,ENTITY,key,revision,action,counterparty,comment,connection=connection)

            def ledger(batch):
                return owner.execute("""SELECT count(*),coalesce(sum(debit_amount),0),coalesce(sum(credit_amount),0)
                    FROM public.transactions WHERE batch_origin='journal' AND batch_number=%s""",(batch,)).fetchone()

            incomplete = uuid4()
            saved = save('p5maker', incomplete, 0, Jsonb([
                dict(account='', debit='', credit='', notes='Incomplete fixture', date=DATE),
            ]))
            reopened = invoke('read_drafts', 'p5maker', ENTITY, incomplete)[0]
            self.assertEqual(reopened['lines'][0]['account'], '')
            self.assertEqual(reopened['revision'], 1)
            error('22023', act, 'p5maker', incomplete, 1, 'post')
            error('22023', save, 'p5maker', incomplete, 1, lines(amount='10.001'))
            unbalanced = lines().obj
            unbalanced[1]['credit'] = '10.00'
            self.assertEqual(save('p5maker', incomplete, 1, Jsonb(unbalanced))['revision'], 2)
            error('OL409', save, 'p5maker', incomplete, 1, lines())
            error('22023', act, 'p5maker', incomplete, 2, 'post')
            error('42501', invoke, 'discard_draft', 'p5viewer', ENTITY, incomplete, 2)
            self.assertEqual(invoke('discard_draft', 'p5maker', ENTITY, incomplete, 2)['revision'], 3)
            self.assertEqual(invoke('read_drafts', 'p5maker', ENTITY, incomplete), [])
            self.assertEqual(owner.execute(
                'SELECT action FROM public.journal_audit WHERE batch_id=%s ORDER BY event_id',
                (saved['batch_id'],),
            ).fetchall(), [('draft_created',), ('draft_saved',), ('draft_discarded',)])

            key=uuid4()
            ordinary=save('p5maker',key,0,lines())
            batch=ordinary['batch_id']
            error('42501',save,'p5outsider',key,1,lines())
            error('42501',save,'p5viewer',key,1,lines())
            error('OL409',save,'p5maker',key,0,lines())
            self.assertEqual(invoke('read_drafts','p5maker',ENTITY,key)[0]['lines'][0]['account'],'P50001')
            self.assertEqual(invoke('read_drafts','p5viewer',ENTITY,key),[])
            error('42501', invoke, 'review_queue', 'p5outsider', ENTITY)
            self.assertEqual(coa('p5admin', 'P5CASH', 1, 'Renamed cash', 'Assets', 'Debit', False, False)['revision'], 2)
            error('OL409', act, 'p5maker', key, 1, 'post')
            self.assertEqual(ledger(batch), (0, 0, 0))
            self.assertEqual(coa('p5admin', 'P5CASH', 2, 'Renamed cash', 'Assets', 'Debit', True, False)['revision'], 3)
            self.assertEqual(owner.execute("""SELECT before_state->>'account_name', after_state->>'account_name',
                (after_state->>'active')::integer FROM oneledger_draft_private.coa_events
                WHERE account_code='P5CASH' ORDER BY revision""").fetchall(),
                [(None, 'Fixture cash', 1), ('Fixture cash', 'Renamed cash', 0), ('Renamed cash', 'Renamed cash', 1)])
            owner.execute("""ALTER TABLE oneledger_draft_private.workflow_events ADD CONSTRAINT p5_forced_failure
                CHECK(action<>'post') NOT VALID""")
            error('23514',act,'p5maker',key,1,'post')
            self.assertEqual(ledger(batch),(0,0,0))
            self.assertEqual(owner.execute('SELECT status FROM public.journal_batches WHERE batch_id=%s',(batch,)).fetchone()[0],'draft')
            self.assertEqual(owner.execute('SELECT count(*) FROM public.ledger_links WHERE source_type=%s AND source_batch_id=%s',('journal',batch)).fetchone()[0],0)
            owner.execute('ALTER TABLE oneledger_draft_private.workflow_events DROP CONSTRAINT p5_forced_failure')
            owner.execute('INSERT INTO public.period_locks(posting_month,locked_by,locked_at) VALUES(%s,%s,CURRENT_TIMESTAMP::text)',(MONTH,'p5admin'))
            error('OL423',act,'p5maker',key,1,'post')
            owner.execute('DELETE FROM public.period_locks WHERE posting_month=%s',(MONTH,))

            def concurrent_post(_):
                with psycopg.connect(OWNER_URL,autocommit=True) as c:
                    return act('p5maker',key,1,'post',connection=c)
            with ThreadPoolExecutor(max_workers=2) as executor:
                results=list(executor.map(concurrent_post,range(2)))
            self.assertEqual([r['status'] for r in results],['posted','posted'])
            self.assertEqual(sorted(r['replayed'] for r in results),[False,True])
            self.assertEqual(ledger(batch),(2,Decimal('10.01'),Decimal('10.01')))
            self.assertEqual(owner.execute('SELECT count(*) FROM public.ledger_links WHERE source_type=%s AND source_batch_id=%s',('journal',batch)).fetchone()[0],2)
            self.assertEqual(owner.execute("""SELECT t.source_account_code, t.phase5_mapping_revision,
                t.account_code, t.debit_amount, t.credit_amount, l.source_account_code
                FROM public.ledger_links k JOIN public.transactions t ON t.record_id=k.transaction_record_id
                JOIN public.journal_lines l ON l.line_id=k.line_id AND l.batch_id=k.source_batch_id
                WHERE k.source_type='journal' AND k.source_batch_id=%s AND t.batch_origin='journal'
                AND t.batch_number=k.source_batch_id ORDER BY t.record_id""", (batch,)).fetchall(), [
                ('P50001', 1, 'P5CASH', Decimal('10.01'), Decimal('0'), 'P50001'),
                ('P50002', 1, 'P5REV', Decimal('0'), Decimal('10.01'), 'P50002'),
            ])
            self.assertEqual(owner.execute(
                'SELECT status, posted_by FROM public.journal_batches WHERE batch_id=%s', (batch,),
            ).fetchone(), ('posted', 'p5maker'))
            self.assertEqual(owner.execute(
                """SELECT actor FROM public.journal_audit WHERE batch_id=%s AND action='workflow_post'""",
                (batch,),
            ).fetchall(), [('p5maker',)])
            self.assertEqual(owner.execute(
                """SELECT actor, revision FROM oneledger_draft_private.workflow_events
                WHERE draft_key=%s AND action='post'""", (key,),
            ).fetchall(), [('p5maker', 2)])
            error('42501',save,'p5maker',key,2,lines())

            ic=uuid4()
            ic_batch=save('p5maker',ic,0,lines(first='P50003'))['batch_id']
            error('OL422',act,'p5maker',ic,1,'post')
            self.assertEqual(act('p5maker',ic,1,'submit',COUNTERPARTY)['status'],'pending_review')
            error('42501',act,'p5maker',ic,2,'approve')
            error('42501',act,'p5outsider',ic,2,'approve')
            error('42501',act,'p5viewer',ic,2,'approve')
            key_text = str(ic)
            maker_row = next(row for row in invoke('review_queue', 'p5maker', ENTITY) if row['draft_key'] == key_text)
            reviewer_row = next(row for row in invoke('review_queue', 'p5reviewer', ENTITY) if row['draft_key'] == key_text)
            self.assertEqual(maker_row['lines'][0]['account'], 'P50003')
            self.assertEqual(reviewer_row['lines'][0]['account'], 'P5IC')
            self.assertTrue(reviewer_row['can_review'])
            error('42501',save,'p5maker',ic,2,lines())
            self.assertEqual(act('p5reviewer',ic,2,'reject')['status'],'rejected')
            self.assertEqual(act('p5maker',ic,3,'reopen')['status'],'draft')
            self.assertEqual(act('p5maker',ic,4,'submit',COUNTERPARTY)['status'],'pending_review')
            self.assertEqual(act('p5reviewer',ic,5,'approve')['status'],'approved')
            # A mapping revision change invalidates the submitted snapshot.
            owner.execute('UPDATE public.tier_account_mappings SET revision=2 WHERE tier=%s AND source_code=%s',(tier,'P50003'))
            error('OL409',act,'p5maker',ic,6,'post')
            self.assertEqual(ledger(ic_batch),(0,0,0))
            act('p5maker',ic,6,'reopen')
            save('p5maker',ic,7,lines(first='P50003'))
            act('p5maker',ic,8,'submit',COUNTERPARTY)
            act('p5reviewer',ic,9,'approve')
            self.assertEqual(act('p5maker',ic,10,'post')['status'],'posted')
            self.assertEqual(ledger(ic_batch),(2,Decimal('10.01'),Decimal('10.01')))

            reversal=uuid4()
            rev=invoke('create_reversal','p5reviewer',ENTITY,key,reversal,DATE)
            error('OL409',invoke,'create_reversal','p5reviewer',ENTITY,key,uuid4(),DATE)
            self.assertEqual(act('p5reviewer',reversal,1,'post')['status'],'posted')
            self.assertEqual(ledger(rev['batch_id']),(2,Decimal('10.01'),Decimal('10.01')))
            self.assertEqual(owner.execute("""SELECT count(*) FROM public.transactions r JOIN public.transactions o
                 ON o.record_id=r.phase5_reverses_record_id WHERE r.batch_number=%s AND r.batch_origin='journal'
                 AND r.account_code=o.account_code AND r.debit_amount=o.credit_amount AND r.credit_amount=o.debit_amount""",
                 (rev['batch_id'],)).fetchone()[0],2)
            self.assertEqual(ledger(batch),(2,Decimal('10.01'),Decimal('10.01')))

            ic_reversal = uuid4()
            ic_rev = invoke('create_reversal', 'p5reviewer', ENTITY, ic, ic_reversal, DATE)
            error('22023', act, 'p5reviewer', ic_reversal, 1, 'post')
            error('22023', act, 'p5reviewer', ic_reversal, 1, 'submit', '992580')
            self.assertEqual(act('p5reviewer', ic_reversal, 1, 'submit', COUNTERPARTY)['status'], 'pending_review')
            error('42501', act, 'p5reviewer', ic_reversal, 2, 'approve')
            self.assertEqual(act('p5admin', ic_reversal, 2, 'approve')['status'], 'approved')
            self.assertEqual(act('p5reviewer', ic_reversal, 3, 'post')['status'], 'posted')
            self.assertEqual(ledger(ic_rev['batch_id']), (2, Decimal('10.01'), Decimal('10.01')))
            self.assertEqual(owner.execute("""SELECT count(*) FROM public.transactions r
                JOIN public.transactions o ON o.record_id=r.phase5_reverses_record_id
                WHERE r.batch_origin='journal' AND r.batch_number=%s AND o.batch_number=%s
                AND r.phase5_counterparty=o.phase5_counterparty AND r.intercompany_flag=1
                AND r.account_code=o.account_code
                AND r.debit_amount=o.credit_amount AND r.credit_amount=o.debit_amount""",
                (ic_rev['batch_id'], ic_batch)).fetchone()[0], 2)

            for role in ('anon','authenticated','service_role','oneledger_fastapi'):
                for tbl in ('public.transactions','public.journal_batches','public.journal_lines','oneledger_draft_private.workflow_events'):
                    self.assertFalse(owner.execute("SELECT has_table_privilege(%s,%s,'INSERT,UPDATE,DELETE')",(role,tbl)).fetchone()[0])
            for role in ('anon','authenticated','service_role'):
                self.assertFalse(owner.execute("SELECT has_schema_privilege(%s,%s,'USAGE')",(role,SCHEMA)).fetchone()[0])
            for name in ('PHASE5_COA_ROLLBACK.sql','PHASE5_WORKFLOW_ROLLBACK.sql','PHASE5_DRAFT_STORAGE_ROLLBACK.sql'):
                owner.execute((ROOT/name).read_text(),prepare=False)
            self.assertFalse(owner.execute("SELECT has_schema_privilege('oneledger_fastapi',%s,'USAGE')",(SCHEMA,)).fetchone()[0])
            self.assertEqual(ledger(batch),(2,Decimal('10.01'),Decimal('10.01')))
            final_rows = accounting_rows()
            for table, original in baseline.items():
                self.assertFalse(original - final_rows[table], f'Pre-existing rows changed in {table}')
