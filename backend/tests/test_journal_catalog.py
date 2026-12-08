import unittest
from unittest.mock import Mock
from app.journal_catalog import build_catalog


def scoped(identity, entity):
    # Fixture policy; production passes app.security.access_for_identity.
    return identity['role'] in ('admin', 'accountant', 'viewer') and (
        identity['role'] == 'admin' or '992580' in identity['entities'] or entity in identity['entities'])


def connection(*results):
    db = Mock()
    db.execute.side_effect = [Mock(**{'fetchall.return_value': rows}) for rows in results]
    return db


class CatalogTests(unittest.TestCase):
    def test_subsidiary_scope_and_leading_zero(self):
        db = connection([{'subsidiary_id': '509004', 'subsidiary_name': 'A', 'erp_tier': 1},
                         {'subsidiary_id': '509024', 'subsidiary_name': 'B', 'erp_tier': 2}],
                        [{'tier': 1, 'code': '0007', 'name': 'Cash', 'corporate_code': '10100'},
                         {'tier': 2, 'code': '0020', 'name': 'Other'}])
        result = build_catalog(db, {'role': 'accountant', 'entities': ['509004']}, scoped)
        self.assertEqual(result['entities'], [{'entity_id': '509004', 'name': 'A', 'catalog_key': 'tier-1'}])
        self.assertEqual(result['catalogs'], {'tier-1': [{'code': '0007', 'name': 'Cash'}]})
        self.assertEqual(db.execute.call_args_list[0].args[1], (['509004'],))
        sql, params = db.execute.call_args_list[1].args
        self.assertEqual(params, ([1],))
        for fragment in ['m.revision > 0', 'm.approved_by IS NOT NULL', 'm.approved_at IS NOT NULL', 'a.active = 1']:
            self.assertIn(fragment, sql)

    def test_hq_and_admin_use_corporate_codes(self):
        for role, entities in [('admin', []), ('accountant', ['992580']), ('viewer', ['992580'])]:
            with self.subTest(role=role):
                db = connection([{'subsidiary_id': '509024', 'subsidiary_name': 'B', 'erp_tier': 2}],
                                [{'code': '10100', 'name': 'Cash'}])
                result = build_catalog(db, {'role': role, 'entities': entities}, scoped)
                self.assertEqual(result['mode'], 'corporate')
                self.assertEqual(result['catalogs'], {'corporate': [{'code': '10100', 'name': 'Cash'}]})
                self.assertEqual(result['can_edit'], role != 'viewer')
                self.assertNotIn('509000', db.execute.call_args_list[0].args[1][0])
                self.assertIn('active = 1', db.execute.call_args_list[1].args[0])

    def test_no_scope_no_queries(self):
        db = connection()
        result = build_catalog(db, {'role': 'accountant', 'entities': []}, scoped)
        self.assertEqual(result['entities'], [])
        self.assertEqual(result['catalogs'], {})
        db.execute.assert_not_called()

    def test_missing_tier_no_fallback(self):
        db = connection([{'subsidiary_id': '509004', 'subsidiary_name': 'A', 'erp_tier': None}])
        result = build_catalog(db, {'role': 'viewer', 'entities': ['509004']}, scoped)
        self.assertFalse(result['can_edit'])
        self.assertIsNone(result['entities'][0]['catalog_key'])
        self.assertEqual(result['catalogs'], {})
        self.assertEqual(db.execute.call_count, 1)

    def test_multiple_assigned_tiers(self):
        db = connection([{'subsidiary_id': '509004', 'subsidiary_name': 'A', 'erp_tier': 1},
                         {'subsidiary_id': '509024', 'subsidiary_name': 'B', 'erp_tier': 2}], [])
        result = build_catalog(db, {'role': 'accountant', 'entities': ['509004', '509024']}, scoped)
        self.assertEqual(result['catalogs'], {'tier-1': [], 'tier-2': []})
        self.assertEqual(db.execute.call_args_list[1].args[1], ([1, 2],))


if __name__ == '__main__':
    unittest.main()
