"""Offline API gate and filter tests for the read-only reconciliation increment."""
import asyncio
import unittest
from unittest.mock import patch
from app import intercompany_reconciliation as ic, financial_statements as f, main
from test_accounting_api import request

class IntercompanyReconciliationTests(unittest.TestCase):
    def test_filters(self):
        for pair in (None,'exceptions','509001:992580','509002:509001'):
            ic.validate('2025-12',pair,0,25)
        for pair in ('509001:509001','509000:509001','509051:509001','x'):
            with self.subTest(pair=pair),self.assertRaises(ValueError):
                ic.validate('2025-12',pair,0,25)
        for args in [('0000-12',None,0,25),('2025-13',None,0,25),('2025-12',None,-1,25),('2025-12',None,0,101)]:
            with self.subTest(args=args),self.assertRaises(ValueError):ic.validate(*args)

    def test_corporate_read_gate(self):
        path='/api/v1/accounting/intercompany-reconciliation'
        q=b'end=2025-12&pair=509001%3A992580'
        with patch.object(main,'get_identity',return_value={'username':'local','role':'accountant','entities':['509001']}),patch.object(f,'enabled',return_value=True),patch.object(f,'combined_enabled',return_value=True),patch.object(ic,'enabled',return_value=True),patch.object(ic,'report') as report:
            self.assertEqual(asyncio.run(request(path,query=q,authenticated=False))[0],401)
            self.assertEqual(asyncio.run(request(path,query=q))[0],403)
            report.assert_not_called()
        with patch.object(main,'get_identity',return_value={'username':'hq','role':'viewer','entities':['992580']}),patch.object(f,'enabled',return_value=True),patch.object(f,'combined_enabled',return_value=True),patch.object(ic,'enabled',return_value=False),patch.object(ic,'report') as report:
            self.assertEqual(asyncio.run(request(path,query=q))[0],503)
            report.assert_not_called()
        with patch.object(main,'get_identity',return_value={'username':'hq','role':'viewer','entities':['992580']}),patch.object(f,'enabled',return_value=True),patch.object(f,'combined_enabled',return_value=True),patch.object(ic,'enabled',return_value=True),patch.object(ic,'report',return_value={'pairs':[]}) as report:
            self.assertEqual(asyncio.run(request(path,query=q)),(200,{'pairs':[]}))
            report.assert_called_once_with('hq','2025-12','509001:992580',0,25)
