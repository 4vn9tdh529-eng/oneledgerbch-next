"""Check exact-source lineage on an isolated, populated Phase 10 restore."""
import os
import unittest
from uuid import uuid4

import psycopg
from psycopg.conninfo import conninfo_to_dict
from psycopg.types.json import Jsonb


URL = os.getenv('ONELEDGER_PHASE10_TEST_URL')


@unittest.skipUnless(URL, 'Requires the isolated populated Phase 10 restore')
class Phase10LineageRehearsal(unittest.TestCase):
    def test_missing_ledger_link_blocks_proposal_and_approval(self):
        config = conninfo_to_dict(URL)
        self.assertEqual(config.get('dbname'), 'phase10_final')
        self.assertEqual(config.get('user'), 'postgres')
        self.assertTrue(config.get('host', '').startswith('/'))
        self.assertNotIn(',', config['host'])
        self.assertNotIn('hostaddr', config)
        with psycopg.connect(URL, autocommit=True) as connection:
            self.assertEqual(connection.execute(
                'SELECT inet_server_addr(), current_database(), current_user'
            ).fetchone(), (None, 'phase10_final', 'postgres'))
            with connection.transaction(force_rollback=True):
                record, = connection.execute("""
                    SELECT t.record_id
                    FROM public.transactions t
                    JOIN public.ledger_links l ON l.transaction_record_id = t.record_id
                    WHERE t.transaction_id LIKE 'OLSEED25-%'
                      AND t.posting_month = '2025-12'
                    ORDER BY t.record_id LIMIT 1
                """).fetchone()
                proposal = uuid4()
                payload = Jsonb({
                    'category': 'investment_equity',
                    'source_ids': [record],
                    'lines': [
                        {'account': '12100', 'debit': '0', 'credit': '1.00'},
                        {'account': '30100', 'debit': '1.00', 'credit': '0'},
                    ],
                })

                def submit(identifier):
                    return connection.execute("""
                        SELECT oneledger_draft_private.elimination_submit(
                            'beta-admin', %s, '2025-12', 'manual', %s, 'Lineage rehearsal', %s
                        )
                    """, (identifier, str(identifier), payload)).fetchone()[0]

                self.assertEqual(submit(proposal)['status'], 'pending')
                connection.execute(
                    'DELETE FROM public.ledger_links WHERE transaction_record_id = %s',
                    (record,),
                )
                with self.assertRaises(psycopg.Error) as invalid, connection.transaction():
                    submit(uuid4())
                self.assertEqual(invalid.exception.sqlstate, '22023')
                with self.assertRaises(psycopg.Error) as stale, connection.transaction():
                    connection.execute("""
                        SELECT oneledger_draft_private.elimination_decide(
                            'beta-hq', %s, 'approved', 'Independent review'
                        )
                    """, (proposal,))
                self.assertEqual(stale.exception.sqlstate, 'OL409')
                self.assertEqual(connection.execute("""
                    SELECT status FROM oneledger_draft_private.elimination_journals
                    WHERE id = %s
                """, (proposal,)).fetchone(), ('pending',))
