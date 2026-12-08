from dataclasses import replace
import unittest

from app.journal_rules import (JournalRuleError, ResolvedLine, decide_review,
                               minor_units, require_posting_review, validate_journal)


class JournalRulesTests(unittest.TestCase):
    def setUp(self):
        self.lines = [ResolvedLine("00100", "10.01", "0", True, False, "0007", 1),
                      ResolvedLine("00200", "0", "10.01", True, False)]
        self.args = dict(entity="509001", posting_date="2026-12-07", lines=self.lines,
                         registry=frozenset({"509001", "509002", "992580"}), period_open=True)

    def validate(self, **kwargs):
        return validate_journal(**(self.args | kwargs))

    def intercompany(self):
        return self.validate(lines=[replace(self.lines[0], intercompany_account=True,
                                            counterparty="509002"), self.lines[1]])

    def decision(self, **kwargs):
        args = dict(journal_id="j1", revision=2, expected_revision=2, status="pending_review",
                    validated=self.intercompany(), creator="maker", submitter="sender",
                    reviewer="checker", reviewer_role="accountant", reviewer_is_hq=True,
                    scope_authorized=True, approved=True, comment="Verified supporting documents")
        return decide_review(**(args | kwargs))

    def post(self, **kwargs):
        args = dict(journal_id="j1", revision=2, status="approved",
                    validated=self.intercompany(), decision=self.decision())
        return require_posting_review(**(args | kwargs))

    def test_exact_amounts(self):
        self.assertEqual(minor_units("0.1") + minor_units("0.20"), 30)
        self.assertEqual(minor_units("999999999999.99"), 99999999999999)

    def test_reject_invalid_amounts(self):
        for value in [1.1, True, None, "-1", "1.001", "1e2", "NaN", "Infinity", " 1", "1000000000000", "١"]:
            with self.subTest(value=value), self.assertRaises(JournalRuleError):
                minor_units(value)

    def test_balanced_and_fingerprint(self):
        first = self.validate()
        self.assertEqual(first.total_minor, 1001)
        self.assertFalse(first.requires_review)
        self.assertEqual(first.fingerprint, self.validate().fingerprint)
        self.assertNotEqual(first.fingerprint, self.validate(lines=[replace(self.lines[0], mapping_revision=2), self.lines[1]]).fingerprint)
        self.assertNotEqual(first.fingerprint, self.validate(posting_date="2026-12-08").fingerprint)

    def test_unbalanced_and_invalid_sides(self):
        for line in [replace(self.lines[0], debit="10"), replace(self.lines[0], credit="1"), replace(self.lines[0], debit="0")]:
            with self.subTest(line=line), self.assertRaises(JournalRuleError):
                self.validate(lines=[line, self.lines[1]])

    def test_entity_date_period(self):
        for kwargs in [dict(entity="509000"), dict(entity="509050"), dict(entity="509003"), dict(posting_date="2026-02-30"), dict(period_open=False)]:
            with self.subTest(kwargs=kwargs), self.assertRaises(JournalRuleError):
                self.validate(**kwargs)

    def test_account_and_mapping(self):
        for line in [replace(self.lines[0], active=False), replace(self.lines[0], mapping_revision=0), replace(self.lines[0], mapping_revision=None), replace(self.lines[0], source_code=None)]:
            with self.subTest(line=line), self.assertRaises(JournalRuleError):
                self.validate(lines=[line, self.lines[1]])

    def test_counterparty(self):
        self.assertTrue(self.intercompany().requires_review)
        for counterparty in [None, "509001", "509000", "509003"]:
            with self.subTest(counterparty=counterparty), self.assertRaises(JournalRuleError):
                self.validate(lines=[replace(self.lines[0], intercompany_account=True, counterparty=counterparty), self.lines[1]])
        with self.assertRaises(JournalRuleError):
            self.validate(lines=[replace(self.lines[0], counterparty="509002"), self.lines[1]])

    def test_independent_approval(self):
        self.assertTrue(self.decision().approved)
        self.assertTrue(self.decision(reviewer_role="admin", reviewer_is_hq=False).approved)
        for kwargs in [dict(reviewer="maker"), dict(reviewer="sender"), dict(reviewer_role="viewer"), dict(reviewer_is_hq=False), dict(scope_authorized=False), dict(expected_revision=1), dict(status="posted"), dict(comment=" ")]:
            with self.subTest(kwargs=kwargs), self.assertRaises(JournalRuleError):
                self.decision(**kwargs)

    def test_posting_review_required_and_current(self):
        self.post()
        for kwargs in [dict(decision=None), dict(decision=self.decision(approved=False)), dict(revision=3), dict(journal_id="other"), dict(status="posted"), dict(validated=replace(self.intercompany(), fingerprint="changed"))]:
            with self.subTest(kwargs=kwargs), self.assertRaises(JournalRuleError):
                self.post(**kwargs)

    def test_ordinary_draft(self):
        self.post(status="draft", validated=self.validate(), decision=None)
        with self.assertRaises(JournalRuleError):
            self.post(status="posted", validated=self.validate(), decision=None)


if __name__ == "__main__":
    unittest.main()
