"""Offline checks for account requests and recovery, no database connection."""
import unittest
from unittest.mock import Mock, patch
from app import accounts

class AccountValidationTests(unittest.TestCase):
    def test_strong_password(self):
        self.assertFalse(accounts.strong_password('short'))
        self.assertTrue(accounts.strong_password('twelvechars!'))

    def test_invalid_account_does_not_touch_database(self):
        with patch.object(accounts,'db',side_effect=AssertionError('Should not connect')):
            with self.assertRaises(ValueError):
                accounts.request_account('Employee','xx','invalid','twelvechars!')

    def test_recovery_email_validation(self):
        with patch.object(accounts,'db',side_effect=AssertionError('Should not connect')):
            with self.assertRaises(ValueError):
                accounts.request_recovery('invalid','')

    def test_role_and_action_validation(self):
        with patch.object(accounts,'db',side_effect=AssertionError('Should not connect')):
            with self.assertRaises(ValueError):
                accounts.approve('admin','someone','guest',[],'approve')
            with self.assertRaises(ValueError):
                accounts.update_employee('admin','someone','guest',[])

    def test_reset_rechecks_token_after_locking_user(self):
        connection = Mock()
        employee = {'username': 'employee'}
        connection.execute.return_value.fetchone.side_effect = [employee, employee, None]
        with patch.object(accounts, 'db') as db:
            db.return_value.__enter__.return_value = connection
            with self.assertRaisesRegex(ValueError, 'invalid or expired'):
                accounts.reset_password('previously-valid-token', 'long-enough-password')

        owner_lookup, employee_lock, token_check = [
            call.args[0] for call in connection.execute.call_args_list
        ]
        self.assertNotIn('FOR UPDATE', owner_lookup)
        self.assertIn('FROM users', employee_lock)
        self.assertIn('FOR UPDATE', employee_lock)
        self.assertIn('used_at IS NULL', token_check)


if __name__ == '__main__':unittest.main()
