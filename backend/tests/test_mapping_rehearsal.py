"""End-to-end API and migration rehearsal on a fresh socket-only Phase 3 schema."""

import asyncio
import hashlib
import os
import secrets
import unittest
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
from unittest.mock import patch
from urllib.parse import quote

from app.security import authenticate
from test_accounting_api import request


ROOT = Path(__file__).resolve().parents[2]
OWNER_URL = os.getenv('ONELEDGER_MAPPING_REHEARSAL_URL')
TIER = '/api/v1/admin/erp-mappings/1'
PASSWORD = 'oneledger-phase4-fixture-only'


@unittest.skipUnless(OWNER_URL, 'Requires a fresh socket-only Phase 3 rehearsal database')
class MappingRehearsal(unittest.TestCase):
    def test_migrate_approve_and_rollback(self):
        import psycopg
        from psycopg.conninfo import conninfo_to_dict

        settings = conninfo_to_dict(OWNER_URL)
        self.assertEqual(settings.get('dbname'), 'oneledger_phase4')
        self.assertNotIn('hostaddr', settings)
        self.assertTrue(settings.get('host', '').startswith('/'))
        self.assertNotIn(',', settings['host'])
        socket = quote(settings['host'], safe='')
        suffix = f"/oneledger_phase4?host={socket}&port={int(settings['port'])}"
        with psycopg.connect(OWNER_URL, autocommit=True) as owner, patch.dict('os.environ', {
            'ONELEDGER_DATABASE_URL': f'postgresql://phase4_reader@{suffix}',
            'ONELEDGER_MAPPING_DATABASE_URL': f'postgresql://phase4_writer@{suffix}',
            'ONELEDGER_SESSION_SECRET': secrets.token_urlsafe(48),
        }):
            self.assertEqual(owner.execute('SELECT inet_server_addr(), current_database()').fetchone(),
                             (None, 'oneledger_phase4'))
            self.assertIsNone(owner.execute("SELECT to_regnamespace('oneledger_mapping_private')").fetchone()[0])

            def script(name):
                owner.execute((ROOT / name).read_text())

            def posted():
                return owner.execute('SELECT to_jsonb(t) FROM public.transactions t ORDER BY record_id').fetchall()

            salt = secrets.token_bytes(16)
            digest = hashlib.pbkdf2_hmac('sha256', PASSWORD.encode(), salt, 600000)
            for username, role in [('phase4admin', 'admin'), ('phase4viewer', 'viewer'), ('phase4accountant', 'accountant')]:
                owner.execute('''
                    INSERT INTO public.users (username, salt, password_hash, role, status)
                    VALUES (%s, %s, %s, %s, 'approved')
                ''', (username, salt, digest, role))
            owner.execute("""
                INSERT INTO public.corporate_accounts (account_code, account_name, category, normal_balance, active)
                VALUES ('00100', 'Cash', 'Assets', 'Debit', 1), ('00200', 'Receivables', 'Assets', 'Debit', 1),
                       ('00999', 'Retired account', 'Assets', 'Debit', 0);
                INSERT INTO public.subsidiaries VALUES ('509001', 'Fixture subsidiary', 'Fixture ERP', 1);
                INSERT INTO public.tier_account_mappings (tier, source_code, corporate_code, changed_by, changed_at)
                VALUES (1, '0007', '00100', 'phase4admin', '2026-01-01'),
                       (1, '0008', '00100', 'phase4admin', '2026-01-01');
                INSERT INTO public.transactions (
                    subsidiary_id, transaction_id, account_code, debit_amount, credit_amount, transaction_date,
                    user_id, source_account_code
                ) VALUES ('509001', 'fixture', '00100', 10, 0, '2026-01-01', 'phase4admin', '0007'),
                         ('509001', 'fixture', '00200', 0, 10, '2026-01-01', 'phase4admin', NULL);
            """)
            before = posted()
            admin = authenticate('phase4admin', PASSWORD)
            self.assertTrue(admin)

            def api(path, method='GET', payload=None, token=admin, query=b''):
                headers = ((b'authorization', f'Bearer {token}'.encode()),) if token else ()
                return asyncio.run(request(path, authenticated=False, method=method, payload=payload,
                                           extra_headers=headers, query=query))

            def approve(source, destination='00100', expected=None):
                return api(TIER + '/approvals', 'POST', {
                    'source_code': source, 'corporate_code': destination, 'expected_revision': expected,
                })

            self.assertEqual(api(TIER)[1]['mappings'][0]['revision'], 0)
            self.assertFalse(api(TIER)[1]['approvals_enabled'])
            self.assertEqual(approve('0007', expected=0)[0], 503)
            script('PHASE3A2_PART2_PROPOSED.sql')
            owner.execute('CREATE ROLE phase4_writer LOGIN IN ROLE oneledger_mapping_executor')
            self.assertTrue(api(TIER)[1]['approvals_enabled'])
            self.assertEqual(api(TIER)[1]['unverified_count'], 2)

            payload = {'source_code': '0007', 'corporate_code': '00100', 'expected_revision': 0}
            for username in ('phase4viewer', 'phase4accountant', None):
                token = authenticate(username, PASSWORD) if username else None
                for path, method, body, query in (
                    (TIER, 'GET', None, b''),
                    (TIER + '/history', 'GET', None, b'source_code=0007'),
                    (TIER + '/approvals', 'POST', payload, b''),
                ):
                    self.assertEqual(api(path, method, body, token, query)[0], 403 if token else 401)
            self.assertEqual(api(TIER + '/approvals', 'POST', {**payload, 'actor': 'someone-else'})[0], 422)
            self.assertEqual(approve('0007', '00999', 0)[0], 422)
            self.assertEqual(approve('0007')[0], 409)
            self.assertEqual(approve('0007', expected=0)[1]['revision'], 1)
            self.assertEqual(approve('0007', '00200', 1)[1]['revision'], 2)
            self.assertEqual(approve('0007', '00100', 1)[0], 409)
            self.assertEqual(approve('0007', '00200', 2)[0], 409)
            for tier in range(2, 5):
                path = f'/api/v1/admin/erp-mappings/{tier}'
                self.assertEqual(api(path)[1]['mappings'], [])
                self.assertEqual(api(path + '/approvals', 'POST', {**payload, 'expected_revision': None})[0], 200)
                self.assertEqual(api(path)[1]['mappings'][0]['revision'], 1)

            with ThreadPoolExecutor(max_workers=2) as executor:
                attempts = list(executor.map(lambda _: approve('race'), range(2)))
            self.assertEqual(sorted(status for status, _ in attempts), [200, 409])

            owner.execute("""
                ALTER TABLE oneledger_mapping_private.mapping_audit
                ADD CONSTRAINT rehearsal_forced_audit_failure
                CHECK (source_code <> 'atomic-test' AND (source_code <> '0007' OR revision < 3))
            """)
            self.assertEqual(approve('atomic-test')[0], 503)
            self.assertEqual(approve('0007', '00100', 2)[0], 503)
            current = api(TIER)[1]['mappings']
            self.assertNotIn('atomic-test', [row['source_code'] for row in current])
            self.assertEqual(current[0]['corporate_code'], '00200')
            self.assertEqual(current[0]['revision'], 2)
            self.assertEqual(posted(), before)

            owner.execute("""
                ALTER TABLE oneledger_mapping_private.mapping_audit DROP CONSTRAINT rehearsal_forced_audit_failure
            """)

            history_path = TIER + '/history'
            history_query = b'source_code=0007'
            status, history = api(history_path, query=history_query)
            self.assertEqual(status, 200)
            self.assertEqual([event['revision'] for event in history], [2, 1])
            self.assertEqual(history[0]['actor'], 'phase4admin')
            self.assertEqual(history[0]['before_state']['corporate_code'], '00100')
            self.assertEqual(history[0]['after_state']['corporate_code'], '00200')
            self.assertEqual(history[1]['action'], 'approve_legacy')

            for role in ('phase4_reader', 'phase4_writer', 'anon', 'authenticated', 'service_role'):
                self.assertFalse(owner.execute("""
                    SELECT has_table_privilege(%s, 'public.tier_account_mappings', 'INSERT,UPDATE,DELETE')
                        OR has_table_privilege(%s, 'oneledger_mapping_private.mapping_audit', 'INSERT,UPDATE,DELETE')
                """, (role, role)).fetchone()[0])
            script('PHASE4_ERP_MAPPING_ROLLBACK.sql')
            self.assertFalse(api(TIER)[1]['approvals_enabled'])
            self.assertEqual(approve('after-rollback')[0], 403)
            self.assertEqual(api(history_path, query=history_query), (200, history))
            self.assertEqual(posted(), before)
