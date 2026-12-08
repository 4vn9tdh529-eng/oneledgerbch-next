import unittest
from pydantic import ValidationError
from app.draft_models import DraftSave, DraftDiscard


class DraftModelTests(unittest.TestCase):
    def setUp(self):
        self.payload = dict(draft_key='570f0f17-85b1-4da2-9583-6e53396a9c54', entity='509004',
                            expected_revision=0, posting_month='2026-12', description='Draft',
                            lines=[dict(account='0007', debit='12.34', credit='', notes='', date='2026-12-07')])

    def check(self, **kwargs):
        return DraftSave.model_validate(self.payload | kwargs)

    def line(self, **kwargs):
        return [self.payload['lines'][0] | kwargs]

    def test_incomplete_and_unbalanced(self):
        self.assertEqual(self.check().lines[0].account, '0007')
        self.assertEqual(self.check(lines=[]).lines, [])
        self.assertEqual(self.check(lines=self.line(account='', debit='')).lines[0].account, '')

    def test_strict_amount(self):
        for amount in [12.34, '1.001', '-1', '1e2', 'NaN', '1000000000000', '١', '00.2']:
            with self.subTest(amount=amount), self.assertRaises(ValidationError):
                self.check(lines=self.line(debit=amount))

    def test_dual_sided(self):
        with self.assertRaises(ValidationError):
            self.check(lines=self.line(credit='0.01'))
        self.check(lines=self.line(credit='0.00'))

    def test_scope_format(self):
        for entity in ['509000', '509051', '50901a', '509004\n', 509004]:
            with self.subTest(entity=entity), self.assertRaises(ValidationError):
                self.check(entity=entity)
        for entity in ['509001', '509050', '992580']:
            self.check(entity=entity)

    def test_revision(self):
        for revision in [-1, True, '0', 2147483647]:
            with self.subTest(revision=revision), self.assertRaises(ValidationError):
                self.check(expected_revision=revision)
        self.check(expected_revision=3)

    def test_dates(self):
        for value in ['2026-11-30', '2026-12-32', '2026120700', '2026-12-7']:
            with self.subTest(date=value), self.assertRaises(ValidationError):
                self.check(lines=self.line(date=value))
        with self.assertRaises(ValidationError):
            self.check(posting_month='0000-12', lines=[])

    def test_actor_cannot_be_supplied(self):
        with self.assertRaises(ValidationError):
            self.check(actor='admin')
        with self.assertRaises(ValidationError):
            self.check(lines=self.line(corporate_code='10100'))

    def test_discard_requires_existing_revision(self):
        values = {k:self.payload[k] for k in ('draft_key', 'entity', 'expected_revision')}
        with self.assertRaises(ValidationError):
            DraftDiscard.model_validate(values)
        DraftDiscard.model_validate(values | {'expected_revision':1})

    def test_bounds_and_nul(self):
        for kwargs in [dict(description='x'*501), dict(lines=self.line(notes='\x00')), dict(lines=self.line(account='x'*129)), dict(lines=self.payload['lines']*1001)]:
            with self.subTest(keys=list(kwargs)), self.assertRaises(ValidationError):
                self.check(**kwargs)


if __name__ == '__main__':
    unittest.main()
