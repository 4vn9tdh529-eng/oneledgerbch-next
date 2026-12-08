import unittest
from pydantic import ValidationError
from app.workflow_models import JournalAction, JournalReversal, PartnerAlias
from app.coa_models import CorporateAccountSave

KEY='570f0f17-85b1-4da2-9583-6e53396a9c54'
OTHER='570f0f17-85b1-4da2-9583-6e53396a9c55'
ACTION=dict(entity='509004',draft_key=KEY,expected_revision=1,action='post')
COA=dict(code='00100',expected_revision=0,name=' Cash ',category='Assets',normal_balance='Debit',active=True,intercompany=False)
REVERSAL=dict(entity='509004',original_key=KEY,new_key=OTHER,reversal_date='2026-12-07')

class WorkflowContractTests(unittest.TestCase):
    def action(self,**kwargs):
        return JournalAction.model_validate(ACTION|kwargs)

    def test_valid_post(self):
        self.assertEqual(self.action().action,'post')

    def test_submit_requires_other_counterparty(self):
        self.assertEqual(self.action(action='submit',counterparty='509024').counterparty,'509024')
        for cp in [None,'509004','509000','509051']:
            with self.subTest(cp=cp),self.assertRaises(ValidationError):
                self.action(action='submit',counterparty=cp)

    def test_request_post_optional_counterparty(self):
        self.assertIsNone(self.action(action='request_post').counterparty)
        self.assertEqual(self.action(action='request_post',counterparty='509024').counterparty,'509024')
        for cp in ['509004','509000','509051']:
            with self.subTest(cp=cp),self.assertRaises(ValidationError):
                self.action(action='request_post',counterparty=cp)

    def test_counterparty_not_overridden(self):
        for action in ['post','approve','reject','reopen','comment']:
            with self.subTest(action=action),self.assertRaises(ValidationError):
                self.action(action=action,counterparty='509024',comment='review')

    def test_required_comment(self):
        for action in ['approve','reject','reopen','comment']:
            self.action(action=action,comment='Reason')
            with self.subTest(action=action),self.assertRaises(ValidationError):
                self.action(action=action,comment=' ')

    def test_standalone_comment(self):
        self.assertEqual(self.action(action='comment',comment='Check source invoice').comment,'Check source invoice')
        for comment in ['', '\t\n', 'x'*2001, '\x00']:
            with self.subTest(comment=comment),self.assertRaises(ValidationError):
                self.action(action='comment',comment=comment)

    def test_partner_identification(self):
        self.assertEqual(self.action(action='identify_partner',counterparty='509024',comment='Verified source').counterparty,'509024')
        for fields in [dict(counterparty=None,comment='Verified'),dict(counterparty='509004',comment='Verified'),dict(counterparty='509024',comment='')]:
            with self.subTest(fields=fields),self.assertRaises(ValidationError):
                self.action(action='identify_partner',**fields)

    def test_partner_alias_contract(self):
        self.assertEqual(PartnerAlias(origin_entity='509004',partner_entity='509024',alias_code='vnd-01').alias_code,'VND-01')
        for fields in [dict(partner_entity='509004'),dict(alias_code='bad alias'),dict(origin_entity='509000')]:
            with self.subTest(fields=fields),self.assertRaises(ValidationError):
                PartnerAlias.model_validate(dict(origin_entity='509004',partner_entity='509024',alias_code='VND-01')|fields)

    def test_identity_and_revision(self):
        for fields in [dict(actor='admin'),dict(role='admin'),dict(expected_revision=True),dict(expected_revision=0),dict(entity='509000'),dict(action='delete'),dict(comment='\x00')]:
            with self.subTest(fields=fields),self.assertRaises(ValidationError):
                self.action(**fields)

    def test_reversal(self):
        self.assertEqual(JournalReversal.model_validate(REVERSAL).reversal_date,'2026-12-07')
        for fields in [dict(new_key=KEY),dict(reversal_date='2026-02-30'),dict(reversal_date='2026120700'),dict(entity='509000'),dict(actor='admin')]:
            with self.subTest(fields=fields),self.assertRaises(ValidationError):
                JournalReversal.model_validate(REVERSAL|fields)

    def test_account_code_preserved(self):
        account=CorporateAccountSave.model_validate(COA)
        self.assertEqual(account.code,'00100')
        self.assertEqual(account.name,'Cash')

    def test_account_contract_strict(self):
        for fields in [dict(code=100),dict(code='001 00'),dict(category='Other'),dict(normal_balance='Credit '),dict(active=1),dict(intercompany='true'),dict(name=' '),dict(name='\x00'),dict(expected_revision=-1),dict(actor='admin')]:
            with self.subTest(fields=fields),self.assertRaises(ValidationError):
                CorporateAccountSave.model_validate(COA|fields)

if __name__=='__main__':
    unittest.main()
