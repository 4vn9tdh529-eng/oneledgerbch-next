import unittest

from scripts.seed_erp_mappings import TIERS, load_manifest, plan_approvals


class MappingSeedTests(unittest.TestCase):
    def setUp(self):
        self.manifest = load_manifest()
        self.accounts = [
            {'account_code': entry['corporate_code'], 'active': True}
            for entry in self.manifest
        ]
        self.tiers = {tier: {'mappings': []} for tier in TIERS}

    def plan(self):
        return plan_approvals(self.manifest, self.accounts, self.tiers)

    def test_all_176_are_distinct_and_rerun_is_empty(self):
        plan = self.plan()
        self.assertEqual(len(plan), 176)
        self.assertEqual(len({item.source_code for item in plan}), 176)
        for item in plan:
            self.assertIsNone(item.expected_revision)
            self.tiers[item.tier]['mappings'].append({
                **item.payload(), 'revision': 1,
            })
        self.assertEqual(self.plan(), [])

    def test_preserves_manual_approval_and_approves_existing_pending_source(self):
        self.tiers[1]['mappings'] = [
            {'source_code': 'MANUAL-STORE', 'corporate_code': '10100', 'revision': 3},
            {'source_code': '000012', 'corporate_code': '10200', 'revision': 0},
        ]
        tier_one = {item.corporate_code: item for item in self.plan() if item.tier == 1}
        self.assertNotIn('10100', tier_one)
        self.assertEqual(tier_one['10200'].source_code, '000012')
        self.assertEqual(tier_one['10200'].expected_revision, 0)

    def test_refuses_collisions_and_ambiguous_pending_sources(self):
        self.tiers[1]['mappings'] = [
            {'source_code': self.manifest[0]['tier_1'], 'corporate_code': '10200', 'revision': 2},
        ]
        with self.assertRaisesRegex(ValueError, 'already points'):
            self.plan()
        self.tiers[1]['mappings'] = [
            {'source_code': 'FIRST', 'corporate_code': '10100', 'revision': 0},
            {'source_code': 'SECOND', 'corporate_code': '10100', 'revision': 0},
        ]
        with self.assertRaisesRegex(ValueError, 'choose among existing'):
            self.plan()

    def test_refuses_an_inactive_expected_corporate_account(self):
        self.accounts[-1]['active'] = False
        with self.assertRaisesRegex(ValueError, self.accounts[-1]['account_code']):
            self.plan()
