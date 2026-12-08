"""Offline API boundary tests; require backend test dependencies."""
import asyncio
import unittest
from unittest.mock import patch
from app import main
from test_accounting_api import request

PATH = '/api/v1/accounting/journal-drafts'
PAYLOAD = dict(draft_key='570f0f17-85b1-4da2-9583-6e53396a9c54', entity='509004',
               expected_revision=0, posting_month='2026-12', description='', lines=[])
IDENTITY = dict(username='maker', role='accountant', entities=['509004'])


class JournalDraftApiTests(unittest.TestCase):
    def test_anonymous_and_cross_entity_blocked(self):
        with patch.object(main.journal_drafts, 'read') as read, patch.object(main, 'get_identity', return_value=IDENTITY):
            self.assertEqual(asyncio.run(request(PATH, authenticated=False, query=b'entity=509004'))[0],401)
            self.assertEqual(asyncio.run(request(PATH, query=b'entity=509024'))[0],403)
            read.assert_not_called()

    def test_disabled_feature_and_viewer_write(self):
        with patch.object(main, 'get_identity', return_value=IDENTITY), patch.object(main.journal_drafts,'enabled',return_value=False), patch.object(main.journal_drafts,'save') as save:
            self.assertEqual(asyncio.run(request(PATH,method='POST',payload=PAYLOAD))[0],503)
            save.assert_not_called()
        with patch.object(main,'get_identity',return_value=IDENTITY|{'role':'viewer'}), patch.object(main.journal_drafts,'enabled',return_value=True), patch.object(main.journal_drafts,'save') as save:
            self.assertEqual(asyncio.run(request(PATH,method='POST',payload=PAYLOAD))[0],403)
            save.assert_not_called()

    def test_actor_is_server_derived(self):
        with patch.object(main,'get_identity',return_value=IDENTITY), patch.object(main.journal_drafts,'enabled',return_value=True), patch.object(main.journal_drafts,'save',return_value={'revision':1}) as save:
            self.assertEqual(asyncio.run(request(PATH,method='POST',payload=PAYLOAD,extra_headers=((b'x-role',b'admin'),)))[0],200)
            self.assertEqual(save.call_args.args[0],'maker')
            self.assertEqual(asyncio.run(request(PATH,method='POST',payload=PAYLOAD|{'actor':'admin'}))[0],422)
            self.assertEqual(save.call_count,1)

    def test_missing_draft(self):
        with patch.object(main,'get_identity',return_value=IDENTITY), patch.object(main.journal_drafts,'enabled',return_value=True), patch.object(main.journal_drafts,'read',return_value=[]):
            self.assertEqual(asyncio.run(request(PATH,query=b'entity=509004&draft_key=570f0f17-85b1-4da2-9583-6e53396a9c54'))[0],404)
