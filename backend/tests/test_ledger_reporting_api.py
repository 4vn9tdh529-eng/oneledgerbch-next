"""ASGI report authorization and validation tests; no production database."""
import asyncio
import unittest
from unittest.mock import patch
from app import main
from test_accounting_api import request

PATH='/api/v1/accounting/ledger-report'
QUERY=b'entity=509004&period=2026-12'
class LedgerReportApiTests(unittest.TestCase):
    def test_anonymous_and_wrong_entity(self):
        with patch.object(main.ledger_reporting,'report') as report, patch.object(main,'get_identity',return_value={'username':'fixture','role':'viewer','entities':['509024']}):
            self.assertEqual(asyncio.run(request(PATH,query=QUERY,authenticated=False))[0],401)
            self.assertEqual(asyncio.run(request(PATH,query=QUERY))[0],403)
            report.assert_not_called()

    def test_scoped_viewer_and_corporate(self):
        for identity in [{'username':'fixture','role':'viewer','entities':['509004']},{'username':'fixture','role':'accountant','entities':['992580']}]:
            with self.subTest(identity=identity),patch.object(main.ledger_reporting,'enabled',return_value=True),patch.object(main.ledger_reporting,'report',return_value={'rows':[]}) as report,patch.object(main,'get_identity',return_value=identity):
                self.assertEqual(asyncio.run(request(PATH,query=QUERY)),(200,{'rows':[]}))
                report.assert_called_once_with('fixture','509004','2026-12',None,0,100)

    def test_invalid_filters_and_disabled(self):
        with patch.object(main.ledger_reporting,'enabled',return_value=False),patch.object(main.ledger_reporting,'report') as report,patch.object(main,'get_identity',return_value={'username':'fixture','role':'admin','entities':[]}):
            for query in [b'entity=509000&period=2026-12',b'entity=509004&period=2026-13',QUERY+b'&limit=251',QUERY+b'&account=bad']:
                self.assertEqual(asyncio.run(request(PATH,query=query))[0],422)
            self.assertEqual(asyncio.run(request(PATH,query=QUERY))[0],503)
            report.assert_not_called()

    def test_no_mutation(self):
        self.assertEqual(asyncio.run(request(PATH,method='POST'))[0],405)
