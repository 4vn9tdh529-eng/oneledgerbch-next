import asyncio
import unittest
from unittest.mock import patch
from app import dashboard as d, financial_statements as f, eliminations, main
from test_accounting_api import request
from test_financial_statements import fixture

class DashboardTests(unittest.TestCase):
    def test_latest_and_exact_income(self):
        data=fixture()
        result=d.build(data,through='2026-12')
        self.assertEqual(result['end'],'2026-01')
        self.assertEqual(result['metrics'],{'revenue':'700.00','expenses':'245.00','other_income':'0.00','net_income':'455.00','cash':'1335.00'})
        self.assertEqual(len(result['months']),1)
        self.assertTrue(result['months'][0]['has_activity'])

    def test_explicit_month_and_no_activity(self):
        result=d.build(fixture(),end='2026-03',through='2026-03')
        self.assertEqual(result['end'],'2026-03')
        self.assertEqual(result['metrics']['net_income'],'455.00')
        self.assertFalse(result['months'][-1]['has_activity'])
        self.assertEqual(result['months'][-1]['net_income'],'0.00')
        data=fixture();data['quality']['posted_rows']=0;data['accounts']=[];data['period_balances']=[]
        out=d.build(data,through='2026-12')
        self.assertFalse(out['has_history']);self.assertIsNone(out['metrics']);self.assertEqual(out['months'],[])

    def test_provisional_and_blocked(self):
        data=fixture();data['entity']='509000';data['basis']='adjusted'
        result=d.build(data,through='2026-12')
        self.assertFalse(result['complete']);self.assertEqual(result['basis'],'adjusted')
        data['quality']['errors']=1
        out=d.build(data,through='2026-12')
        self.assertTrue(out['blocked']);self.assertIsNone(out['metrics'])

    def test_gate(self):
        path='/api/v1/accounting/dashboard'
        with patch.object(main,'get_identity') as identity,patch.object(f,'enabled',return_value=True),patch.object(f,'combined_enabled',return_value=True),patch.object(eliminations,'enabled',return_value=True),patch.object(d,'report',return_value={'entity':'509004'}) as report:
            identity.return_value={'username':'local','role':'viewer','entities':['509004']}
            self.assertEqual(asyncio.run(request(path,query=b'entity=509000'))[0],403)
            self.assertEqual(asyncio.run(request(path,query=b'entity=509005'))[0],403)
            self.assertEqual(asyncio.run(request(path,query=b'entity=509004&basis=adjusted'))[0],422)
            report.assert_not_called()
            self.assertEqual(asyncio.run(request(path,query=b'entity=509004&end=2026-01'))[0],200)
            report.assert_called_once_with('local','509004','2026-01','combined')
            identity.return_value={'username':'hq','role':'viewer','entities':['992580']}
            self.assertEqual(asyncio.run(request(path,query=b'entity=509000&basis=adjusted'))[0],200)
            with patch.object(eliminations,'enabled',return_value=False):
                self.assertEqual(asyncio.run(request(path,query=b'entity=509000&basis=adjusted'))[0],503)
