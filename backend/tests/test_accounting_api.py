"""Exercise the ASGI request/response layer while keeping account and DB fixtures offline."""

import asyncio
import json
import unittest
from unittest.mock import patch

from app import main


PATHS = (
    '/api/v1/accounting/subsidiaries',
    '/api/v1/accounting/corporate-accounts',
    '/api/v1/admin/erp-mappings/1',
)


async def request(path, authenticated=True, method='GET', query=b'', extra_headers=(), payload=None,
                  client=('127.0.0.1', 54321)):
    messages = []

    async def receive():
        return {'type': 'http.request', 'body': json.dumps(payload).encode() if payload is not None else b'', 'more_body': False}

    async def send(message):
        messages.append(message)

    headers = [(b'authorization', b'Bearer test-session')] if authenticated else []
    if payload is not None:
        headers.append((b'content-type', b'application/json'))
    await main.app({
        'type': 'http', 'asgi': {'version': '3.0'}, 'http_version': '1.1',
        'scheme': 'http', 'method': method, 'path': path, 'root_path': '',
        'query_string': query, 'headers': [*headers, *extra_headers], 'client': client,
    }, receive, send)
    return messages[0]['status'], json.loads(messages[1]['body'])


class AccountingApiTests(unittest.TestCase):
    def test_anonymous_and_invalid_sessions_are_denied_before_queries(self):
        with patch.object(main.accounting, 'db') as db, patch.object(main, 'get_identity', return_value=None):
            for path in PATHS:
                with self.subTest(path=path):
                    self.assertEqual(asyncio.run(request(path, authenticated=False))[0], 401)
                    self.assertEqual(asyncio.run(request(path))[0], 401)
            db.assert_not_called()

    def test_missing_configuration_fails_closed(self):
        with patch.dict('os.environ', {}, clear=True), patch.object(main.accounting, 'db') as db:
            for path in PATHS:
                self.assertEqual(asyncio.run(request(path))[0], 503)
            db.assert_not_called()

    def test_subsidiary_only_users_cannot_read_reference_data(self):
        with patch.object(main.accounting, 'db') as db, patch.object(main, 'get_identity') as identity:
            for role in ('accountant', 'viewer'):
                identity.return_value = {'role': role, 'entities': ['509004']}
                for path in PATHS:
                    with self.subTest(role=role, path=path):
                        self.assertEqual(asyncio.run(request(path))[0], 403)
            db.assert_not_called()

    def test_corporate_grant_allows_only_chart_of_accounts_for_non_admin(self):
        user = {'role': 'viewer', 'entities': ['992580']}
        account = {'account_code': '00100', 'account_name': 'Example', 'category': 'Assets',
                   'active': 1, 'normal_balance': 'Debit'}
        with patch.object(main, 'get_identity', return_value=user), patch.object(
            main.accounting, 'list_corporate_accounts', return_value=[account]
        ):
            self.assertEqual(asyncio.run(request(PATHS[0]))[0], 403)
            self.assertEqual(asyncio.run(request(PATHS[2]))[0], 403)
            status, rows = asyncio.run(request(PATHS[1]))
            self.assertEqual(status, 200)
            self.assertEqual(rows[0]['account_code'], '00100')
            self.assertIs(rows[0]['active'], True)

    def test_admin_can_read_pending_rows_in_all_tiers(self):
        with patch.object(main, 'get_identity', return_value={'role': 'admin', 'entities': []}), patch.object(
            main.mappings, 'db'
        ) as db, patch.dict('os.environ', {'ONELEDGER_MAPPING_DATABASE_URL': ''}):
            pending = {'source_code': '001', 'corporate_code': '010', 'account_name': 'Cash',
                       'revision': 0, 'approved_by': None, 'approved_at': None}
            db.return_value.__enter__.return_value.execute.return_value.fetchall.return_value = [pending]
            for tier in range(1, 5):
                self.assertEqual(
                    asyncio.run(request(f'/api/v1/admin/erp-mappings/{tier}')),
                    (200, {'mappings': [pending], 'unverified_count': 1, 'approvals_enabled': False}),
                )
            self.assertEqual(asyncio.run(request('/api/v1/admin/erp-mappings/5'))[0], 422)
            self.assertEqual(asyncio.run(request(PATHS[2], method='POST'))[0], 405)


    def test_entity_scope_is_enforced_for_api_sessions(self):
        with patch.object(main, 'get_identity') as identity:
            identity.return_value = {'role': 'accountant', 'entities': ['509004']}
            self.assertEqual(asyncio.run(request('/api/v1/access/entities/509004', query=b'action=write'))[0], 200)
            self.assertEqual(asyncio.run(request('/api/v1/access/entities/509005'))[0], 403)
            identity.return_value = {'role': 'viewer', 'entities': ['509004']}
            self.assertEqual(asyncio.run(request('/api/v1/access/entities/509004', query=b'action=write'))[0], 403)
            identity.return_value = {'role': 'accountant', 'entities': ['992580']}
            for entity in range(509001, 509051):
                self.assertEqual(asyncio.run(request(f'/api/v1/access/entities/{entity}'))[0], 200)
            self.assertEqual(asyncio.run(request('/api/v1/access/entities/509000', query=b'action=write'))[0], 403)

    def test_client_headers_and_query_cannot_escalate_permissions(self):
        claims = ((b'x-role', b'admin'), (b'x-entity-id', b'992580'))
        with patch.object(main, 'get_identity', return_value={'role': 'accountant', 'entities': ['509004']}), patch.object(
            main.accounting, 'db'
        ) as db:
            for path in PATHS:
                self.assertEqual(
                    asyncio.run(request(path, query=b'role=admin&entity_id=992580', extra_headers=claims))[0], 403
                )
            db.assert_not_called()
