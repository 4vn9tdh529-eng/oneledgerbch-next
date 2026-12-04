"""Run once from backend root: python3 -m app.setup_accounts

Additive migration. Does not delete existing users, passwords, or accounting records.
"""
from .accounts import initialize

if __name__ == '__main__':
    initialize()
    print('Account-management tables are ready. Existing users were preserved.')
