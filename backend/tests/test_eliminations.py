"""Offline Phase 10 contracts. Database workflow tests run against the isolated rehearsal."""
import asyncio
import unittest
from uuid import uuid4
from unittest.mock import patch
from pydantic import ValidationError
from app import main, eliminations as e, financial_statements as f
from test_accounting_api import request
from test_financial_statements import fixture,statement,line

PATH='/api/v1/accounting/eliminations'
def proposal(**kwargs):
    return dict(id=str(uuid4()),period='2025-12',kind='match',reference='IC-001',rationale='Compared both original invoices',receivable_id=11,payable_id=12)|kwargs

class EliminationTests(unittest.TestCase):
    def test_proposal_contract(self):
        self.assertEqual(e.Proposal.model_validate(proposal()).receivable_id,11)
        for bad in [dict(payable_id=11),dict(period='0000-12'),dict(reference=' '),dict(source_ids=[5]),dict(receivable_id='11'),dict(original_id=str(uuid4()))]:
            with self.subTest(bad=bad),self.assertRaises(ValidationError):e.Proposal.model_validate(proposal(**bad))
        data=proposal(kind='manual',receivable_id=None,payable_id=None,category='investment_equity',source_ids=[5,6],lines=[dict(account='12100',debit='0',credit='100.00'),dict(account='30100',debit='100.00',credit='0')])
        self.assertEqual(len(e.Proposal.model_validate(data).lines),2)
        with self.assertRaises(ValidationError):e.Proposal.model_validate(data|{'source_ids':[5,5]})
        with self.assertRaises(ValidationError):e.Proposal.model_validate(data|{'lines':[dict(account='12100',debit='0.001',credit='100'),dict(account='30100',debit='100',credit='0')]})
        self.assertEqual(e.Proposal.model_validate(proposal(kind='reversal',receivable_id=None,payable_id=None,original_id=str(uuid4()))).kind,'reversal')

    def test_scope_and_feature_gate(self):
        with patch.object(f,'enabled',return_value=True),patch.object(f,'combined_enabled',return_value=True),patch.object(e,'enabled',return_value=True),patch.object(e,'submit') as submit,patch.object(main,'get_identity') as identity:
            self.assertEqual(asyncio.run(request(PATH,method='POST',payload=proposal(),authenticated=False))[0],401)
            for user in [dict(username='v',role='viewer',entities=['992580']),dict(username='local',role='accountant',entities=['509001'])]:
                identity.return_value=user
                self.assertEqual(asyncio.run(request(PATH,method='POST',payload=proposal()))[0],403)
            submit.assert_not_called()
            identity.return_value=dict(username='hq',role='accountant',entities=['992580'])
            submit.return_value={'status':'pending'}
            self.assertEqual(asyncio.run(request(PATH,method='POST',payload=proposal())),(200,{'status':'pending'}))
            self.assertEqual(submit.call_args.args[0],'hq')
            with patch.object(e,'enabled',return_value=False):
                self.assertEqual(asyncio.run(request(PATH,query=b'period=2025-12'))[0],503)

    def test_adjusted_report_provisional(self):
        data=fixture();data['entity']='509000';data['basis']='adjusted';data['quality']['adjustment_rows']=2
        report=statement('income','monthly',data=data)
        self.assertEqual(report['basis'],'adjusted')
        self.assertFalse(report['complete'])
        self.assertIn('after approved adjustments',report['title'])
        self.assertTrue(any('2 approved adjustment lines' in w for w in report['warnings']))
        self.assertEqual(line(report,'Net income (posted movement)')['values'],['455.00'])
