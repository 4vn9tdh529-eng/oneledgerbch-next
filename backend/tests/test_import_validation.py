import unittest
from app.import_validation import ApprovedMapping, ImportFormatError, validate_csv

HEADER = 'transaction_id,account_code,debit_amount,credit_amount,transaction_date,subsidiary_id,intercompany_flag,counterparty_id,notes\n'
GOOD = 'T01,0007,10.01,,2026-12-07,509004,0,,Cash\nT01,0008,,10.01,2026-12-07,509004,0,,Revenue\n'
MAP = {'0007': ApprovedMapping('10100', 2, True), '0008': ApprovedMapping('40100', 1, True)}


class ImportValidationTests(unittest.TestCase):
    def check(self, body=GOOD, header=HEADER, mappings=MAP):
        return validate_csv((header+body).encode(), entity='509004', month='2026-12',
                            registry=frozenset({'509004','509024'}), mappings=mappings)

    def codes(self, result):
        return {i['code'] for i in result['issues']}

    def test_valid_exact_amounts_and_leading_zero(self):
        result = self.check()
        self.assertTrue(result['validation_passed'])
        self.assertEqual(result['rows'][0]['raw']['account_code'], '0007')
        self.assertEqual(result['rows'][0]['mapping_revision'], 2)
        self.assertEqual(result['total_debit_minor'], 1001)
        self.assertEqual(result['total_credit_minor'], 1001)
        self.assertEqual(result['file_sha256'], self.check()['file_sha256'])

    def test_unmapped_preserved(self):
        result = self.check(GOOD.replace('0007','0099'))
        self.assertIn('unmapped_account', self.codes(result))
        self.assertEqual(len(result['rows']), 2)
        self.assertIsNone(result['rows'][0]['corporate_code'])

    def test_inactive_and_unapproved(self):
        for mapping, code in [(ApprovedMapping('10100',2,False),'inactive_account'),(ApprovedMapping('10100',0,True),'unmapped_account')]:
            self.assertIn(code,self.codes(self.check(mappings=MAP|{'0007':mapping})))

    def test_wrong_entity_and_month(self):
        result=self.check(GOOD.replace('509004','509024').replace('2026-12-07','2026-11-07'))
        self.assertTrue({'wrong_entity','invalid_or_out_of_period_date'}<=self.codes(result))

    def test_invalid_amounts(self):
        for amount in ['10.001','-10','1e2','NaN',' 10','00.1']:
            with self.subTest(amount=amount):
                self.assertIn('invalid_amount_or_side',self.codes(self.check(GOOD.replace('10.01',amount))))

    def test_transaction_balance_not_only_file(self):
        result=self.check(GOOD.replace('T01,0008','T02,0008'))
        self.assertIn('unbalanced_transaction',self.codes(result))
        self.assertEqual(result['total_debit_minor'],result['total_credit_minor'])

    def test_malformed_headers_and_rows(self):
        for header,body in [(HEADER.replace('notes','transaction_id'),GOOD),(HEADER,'T01,0007\n'),(HEADER,''),(HEADER,GOOD+'"broken\n')]:
            with self.subTest(body=body),self.assertRaises(ImportFormatError):
                self.check(body,header)

    def test_intercompany_review_required(self):
        result=self.check(GOOD.replace('509004,0,,Cash','509004,1,509024,Cash'))
        self.assertTrue(result['requires_review'])
        self.assertTrue(result['validation_passed'])
        result=self.check(mappings=MAP|{'0007':ApprovedMapping('10600',1,True,True)})
        self.assertIn('invalid_counterparty',self.codes(result))
        self.assertFalse(result['validation_passed'])

    def test_partner_alias_and_row_specific_detection(self):
        body=GOOD.replace('509004,0,,Cash','509004,0,v-024,Cash')
        result=validate_csv((HEADER+body).encode(),entity='509004',month='2026-12',registry=frozenset({'509004','509024'}),mappings=MAP,partner_aliases={'V-024':'509024'})
        self.assertTrue(result['validation_passed'])
        self.assertTrue(result['rows'][0]['intercompany'])
        self.assertEqual(result['rows'][0]['resolved_counterparty'],'509024')
        self.assertFalse(result['rows'][1]['intercompany'])
        self.assertIsNone(result['rows'][1]['resolved_counterparty'])
        self.assertEqual(result['review_transaction_count'],1)

    def test_auto_detection_does_not_require_source_flag(self):
        result=self.check(GOOD.replace('509004,0,,Cash','509004,0,509024,Cash'),mappings=MAP|{'0007':ApprovedMapping('10600',1,True,True)})
        self.assertTrue(result['validation_passed'])
        self.assertTrue(result['requires_review'])

    def test_partner_conflict_is_resolved_before_group_check(self):
        body=GOOD.replace('509004,0,,Cash','509004,1,509024,Cash').replace('509004,0,,Revenue','509004,1,V-024,Revenue')
        result=validate_csv((HEADER+body).encode(),entity='509004',month='2026-12',registry=frozenset({'509004','509024'}),mappings=MAP,partner_aliases={'V-024':'509024'})
        self.assertTrue(result['validation_passed'])

    def test_bom_and_quoted_notes(self):
        result=self.check(GOOD.replace('Cash','"Cash, adjusted"'), '\ufeff'+HEADER)
        self.assertTrue(result['validation_passed'])
        self.assertEqual(result['rows'][0]['raw']['notes'],'Cash, adjusted')

    def test_invalid_file_and_entity(self):
        for raw in [b'',b'\xff',b'\x00']:
            with self.assertRaises(ImportFormatError):
                validate_csv(raw,entity='509004',month='2026-12',registry=frozenset({'509004'}),mappings=MAP)
        with self.assertRaises(ImportFormatError):
            validate_csv((HEADER+GOOD).encode(),entity='509000',month='2026-12',registry=frozenset({'509000'}),mappings=MAP)


if __name__=='__main__':
    unittest.main()
