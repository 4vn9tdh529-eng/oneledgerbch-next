import unittest
from app.import_validation import derive_import_entity,ImportFormatError

class ImportEntityTests(unittest.TestCase):
    def test_explicit_entity(self):
        self.assertEqual(derive_import_entity(b'subsidiary_id,transaction_id\n509004,A\n509004,A\n'),'509004')
        self.assertEqual(derive_import_entity(b'\xef\xbb\xbftransaction_id,subsidiary_id\nA,992580\n'),'992580')
    def test_fail_closed(self):
        for raw in (b'transaction_id\nA\n',b'subsidiary_id\n509004\n509024\n',b'subsidiary_id\n509000\n',b'subsidiary_id\n\n',b'subsidiary_id,transaction_id\n509004\n',b'subsidiary_id,subsidiary_id\n509004,509024\n'):
            with self.subTest(raw=raw),self.assertRaises(ImportFormatError):
                derive_import_entity(raw)
