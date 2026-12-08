"""ASGI tests for the journal catalog authorization and response boundary."""
import asyncio
import unittest
from unittest.mock import patch
from app import main
from test_accounting_api import request

PATH = '/api/v1/accounting/journal-catalog'


class JournalCatalogApiTests(unittest.TestCase):
    def test_invalid_identity_is_denied_before_catalog(self):
        with patch.object(main.accounting, 'journal_catalog') as catalog, patch.object(main, 'get_identity', return_value=None):
            self.assertEqual(asyncio.run(request(PATH, authenticated=False))[0], 401)
            self.assertEqual(asyncio.run(request(PATH))[0], 401)
            catalog.assert_not_called()

    def test_unauthorized_role(self):
        with patch.object(main.accounting, 'journal_catalog') as catalog, patch.object(main, 'get_identity', return_value={'role': 'guest', 'entities': []}):
            self.assertEqual(asyncio.run(request(PATH))[0], 403)
            catalog.assert_not_called()

    def test_client_claims_do_not_change_server_identity(self):
        identity = {'username': 'fixture', 'role': 'accountant', 'entities': ['509004']}
        result = {'mode': 'local', 'can_edit': True, 'entities': [], 'catalogs': {}}
        with patch.object(main.accounting, 'journal_catalog', return_value=result) as catalog, patch.object(main, 'get_identity', return_value=identity):
            code, body = asyncio.run(request(PATH, query=b'role=admin&entity=992580', extra_headers=((b'x-role', b'admin'),)))
            self.assertEqual((code, body), (200, result))
            catalog.assert_called_once_with(identity)

    def test_endpoint_has_no_mutation_method(self):
        with patch.object(main.accounting, 'journal_catalog') as catalog:
            self.assertEqual(asyncio.run(request(PATH, method='POST'))[0], 405)
            catalog.assert_not_called()
