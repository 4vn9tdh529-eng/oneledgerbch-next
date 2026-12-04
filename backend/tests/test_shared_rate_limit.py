"""Exercise shared authentication throttling in separate FastAPI processes."""

import hashlib
import json
import os
from pathlib import Path
import secrets
import subprocess
import sys
import unittest
from urllib.parse import quote

import psycopg
from psycopg.conninfo import conninfo_to_dict

ROOT = Path(__file__).resolve().parents[2]
OWNER_URL = os.getenv('ONELEDGER_MAPPING_REHEARSAL_URL')
WORKER = """
import asyncio
import json
import sys
from test_accounting_api import request

async def run():
    results = await asyncio.gather(*[
        request('/api/v1/auth/login', authenticated=False, method='POST', client=(sys.argv[1], 12345),
                payload={'username': 'parallel-user' if i % 2 else ' Parallel-User ',
                         'password': 'wrong-fixture-password'})
        for i in range(12)
    ])
    print(json.dumps([status for status, _ in results]))

asyncio.run(run())
"""


@unittest.skipUnless(OWNER_URL, 'Requires the socket-only Phase 4 rehearsal database')
class SharedRateLimitTests(unittest.TestCase):
    def test_independent_instances_share_atomic_windows(self):
        settings = conninfo_to_dict(OWNER_URL)
        self.assertEqual(settings.get('dbname'), 'oneledger_phase4')
        self.assertNotIn('hostaddr', settings)
        self.assertTrue(settings.get('host', '').startswith('/'))
        self.assertNotIn(',', settings['host'])
        socket = quote(settings['host'], safe='')
        api_url = f"postgresql://phase4_reader@/oneledger_phase4?host={socket}&port={int(settings['port'])}"
        env = {**os.environ, 'PYTHONPATH': 'tests:.', 'ONELEDGER_DATABASE_URL': api_url,
               'ONELEDGER_SESSION_SECRET': secrets.token_urlsafe(48), 'ONELEDGER_SHARED_RATE_LIMIT': '1'}
        with psycopg.connect(OWNER_URL, autocommit=True) as owner:
            self.assertEqual(owner.execute('SELECT inet_server_addr(), current_database()').fetchone(),
                             (None, 'oneledger_phase4'))
            owner.execute((ROOT / 'ALPHA1_SHARED_RATE_LIMIT.sql').read_text())
            workers = []
            try:
                for ip_address in ('192.0.2.11', '192.0.2.12'):
                    workers.append(subprocess.Popen(
                        [sys.executable, '-B', '-c', WORKER, ip_address], env=env, cwd=ROOT / 'backend',
                        stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True,
                    ))
                statuses = []
                for worker in workers:
                    output, errors = worker.communicate(timeout=30)
                    self.assertEqual(worker.returncode, 0, errors)
                    statuses.extend(json.loads(output))
                self.assertCountEqual(statuses, [401] * 8 + [429] * 16)
            finally:
                for worker in workers:
                    if worker.poll() is None:
                        worker.kill()
                        worker.communicate()

            counts = owner.execute("""
                SELECT kind, sum(cardinality(attempts)) FROM oneledger_rate_private.buckets
                GROUP BY kind ORDER BY kind
            """).fetchall()
            self.assertEqual(counts, [('ip', 8), ('user', 8)])

            with psycopg.connect(api_url, autocommit=True, prepare_threshold=None) as runtime:
                for sql in (
                    'SELECT * FROM oneledger_rate_private.buckets',
                    'DELETE FROM oneledger_rate_private.buckets',
                ):
                    with self.assertRaises(psycopg.errors.InsufficientPrivilege):
                        runtime.execute(sql)
                ip = hashlib.sha256(b'fixture-other-ip').hexdigest()
                for _ in range(40):
                    self.assertEqual(runtime.execute(
                        'SELECT oneledger_rate_private.check_and_record(%s, NULL)', (ip,)
                    ).fetchone()[0], 0)
                self.assertGreater(runtime.execute(
                    'SELECT oneledger_rate_private.check_and_record(%s, NULL)', (ip,)
                ).fetchone()[0], 0)
                owner.execute("""
                    UPDATE oneledger_rate_private.buckets
                    SET attempts = ARRAY[clock_timestamp() - interval '6 minutes'],
                        expires_at = clock_timestamp() - interval '1 minute'
                """)
                self.assertEqual(runtime.execute(
                    'SELECT oneledger_rate_private.check_and_record(%s, NULL)', (ip,)
                ).fetchone()[0], 0)
                self.assertEqual(owner.execute(
                    'SELECT count(*) FROM oneledger_rate_private.buckets'
                ).fetchone()[0], 1)
                owner.execute((ROOT / 'ALPHA1_SHARED_RATE_LIMIT_ROLLBACK.sql').read_text())
                with self.assertRaises(psycopg.errors.InsufficientPrivilege):
                    runtime.execute('SELECT oneledger_rate_private.check_and_record(%s, NULL)', (ip,))
            blocked = subprocess.run(
                [sys.executable, '-B', '-c', WORKER, '192.0.2.11'], env=env, cwd=ROOT / 'backend',
                capture_output=True, text=True, check=True, timeout=30,
            )
            self.assertEqual(json.loads(blocked.stdout), [503] * 12)
