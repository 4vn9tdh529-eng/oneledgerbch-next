"""Offline tests: do not connect to real Supabase or use real credentials."""
import os
import sys
import types
import hashlib
import unittest
from unittest.mock import patch
from pathlib import Path

# Stub the psycopg driver so the test runs without network/package installation.
try:
    import psycopg
except ModuleNotFoundError:
    psycopg = types.ModuleType('psycopg')
    rows = types.ModuleType('psycopg.rows')
    rows.dict_row = object()
    psycopg.rows = rows
    sys.modules['psycopg'] = psycopg
    sys.modules['psycopg.rows'] = rows

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from app import security
from app.limiter import check_and_record

salt = b'example-salt-123'
password = 'sample-pass-123456'
digest = hashlib.pbkdf2_hmac('sha256', password.encode(), salt, 600000)
users = {'employee': {'username': 'employee', 'salt': salt, 'password_hash': digest,
                      'role': 'accountant', 'status': 'approved'}}

class Cursor:
    def __init__(self, rows): self.rows = rows
    def fetchone(self): return self.rows[0] if self.rows else None
    def fetchall(self): return self.rows

class FakeConnection:
    def __enter__(self): return self
    def __exit__(self, *_): pass
    def execute(self, statement, args):
        if 'FROM users' in statement: return Cursor([users[args[0]]] if args[0] in users else [])
        if 'FROM entity_access' in statement: return Cursor([{'entity_id': '509004'}])
        raise AssertionError(statement)

class SecurityTests(unittest.TestCase):
    def setUp(self):
        users['employee']['status'] = 'approved'
        self.env = patch.dict(os.environ, {
            'ONELEDGER_DATABASE_URL': 'postgresql://test.invalid/test',
            'ONELEDGER_SESSION_SECRET': 'secret' * 10,
        })
        self.env.start()
        self.conn = patch.object(sys.modules['psycopg'], 'connect', lambda *a, **kw: FakeConnection(), create=True)
        self.conn.start()

    def tearDown(self):
        self.conn.stop()
        self.env.stop()

    def test_login_permissions_revocation(self):
        self.assertIsNone(security.authenticate('employee', 'bad'))
        token = security.authenticate('employee', password)
        self.assertIsNotNone(token)
        identity = security.get_identity(token)
        self.assertEqual(identity['role'], 'accountant')
        self.assertEqual(identity['entities'], ['509004'])
        self.assertIsNone(security.get_identity(token + 'tamper'))
        users['employee']['status'] = 'denied'
        self.assertIsNone(security.get_identity(token))

    def test_throttling(self):
        for i in range(8):
            self.assertEqual(check_and_record('user:unique-smoke-user', 'ip:unique-smoke-ip'), 0)
        self.assertGreater(check_and_record('user:unique-smoke-user', 'ip:unique-smoke-ip'), 0)

if __name__ == '__main__':
    unittest.main()
