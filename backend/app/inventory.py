"""Read-only Supabase inventory for OneLedger Phase 3A.

Run from existing backend directory:
    python3 -m app.inventory

No schema changes, no user data, no financial amounts, no password output.
Requires ONELEDGER_DATABASE_URL in the environment (already used by FastAPI).
"""
from __future__ import annotations

import os
import sys
from collections import OrderedDict

try:
    import psycopg
except ImportError:
    print('Install the existing backend dependencies: python3 -m pip install -r requirements.txt')
    raise SystemExit(1)

# Explicit allowlist. No SQL identifiers are accepted from the command line.
TABLES = OrderedDict([
    ('subsidiaries', 'Subsidiary registry'),
    ('corporate_accounts', 'Corporate chart of accounts'),
    ('tier_account_mappings', 'Shared ERP tier mappings'),
    ('erp_modernization', 'ERP modernization tracker'),
    ('journal_batches', 'Manual journal batches'),
    ('journal_lines', 'Manual journal lines'),
    ('import_batches', 'Excel import batches'),
    ('import_lines', 'Excel import lines'),
    ('transactions', 'Posted general ledger transactions'),
    ('ledger_links', 'Journal-to-ledger lineage'),
    ('mapping_review_queue', 'Unmapped account approval queue'),
    ('journal_audit', 'Manual journal audit history'),
    ('account_audit', 'Chart of accounts audit history'),
    ('import_audit', 'Import audit history'),
])

COLUMN_CHECKS = {
    'subsidiaries': {'subsidiary_id', 'subsidiary_name', 'erp_tier'},
    'corporate_accounts': {'account_code', 'account_name', 'category', 'active'},
    'tier_account_mappings': {'tier', 'source_code', 'corporate_code'},
    'journal_batches': {'batch_id', 'status', 'posting_month'},
    'journal_lines': {'batch_id', 'subsidiary_id', 'account_code'},
    'import_batches': {'batch_id', 'status', 'subsidiary_id'},
    'transactions': {'subsidiary_id', 'account_code', 'debit_amount', 'credit_amount'},
}


def build_inventory(connection):
    """Build safe diagnostic lines from an existing psycopg connection.

    Only aggregate table counts, code identifiers and schema names are returned.
    No password data or transaction amounts are queried.
    """
    lines = ['ONELEDGER 1.0 — PHASE 3A READ-ONLY INVENTORY', '']
    with connection.cursor() as cur:
        cur.execute('''SELECT table_name, column_name FROM information_schema.columns
                       WHERE table_schema='public' AND table_name = ANY(%s)''',
                    (list(TABLES),))
        columns = {}
        for table, col in cur.fetchall():
            columns.setdefault(table, set()).add(col)

        for table, label in TABLES.items():
            if table not in columns:
                lines.append(f'  MISSING  {label} ({table})')
                continue
            cur.execute(f'SELECT COUNT(*) FROM public.{table}')
            count = cur.fetchone()[0]
            missing = sorted(COLUMN_CHECKS.get(table, set()) - columns[table])
            suffix = f' | missing expected columns: {", ".join(missing)}' if missing else ''
            lines.append(f'  FOUND    {label}: {count:,} rows{suffix}')

        lines.append('')
        if 'subsidiaries' in columns and {'subsidiary_id', 'erp_tier'} <= columns['subsidiaries']:
            cur.execute('''SELECT COALESCE(erp_tier::text,'Unassigned'),COUNT(*)
                           FROM public.subsidiaries WHERE subsidiary_id BETWEEN '509001' AND '509050'
                           GROUP BY erp_tier ORDER BY 1''')
            lines.append('Subsidiary tiers (operating subsidiaries only):')
            lines.extend(f'  Tier {tier}: {n}' for tier, n in cur.fetchall())
            cur.execute("SELECT COUNT(*) FROM public.subsidiaries WHERE subsidiary_id BETWEEN '509001' AND '509050'")
            lines.append(f'  Operating subsidiaries recorded: {cur.fetchone()[0]} / 50')
            lines.append('')

        if 'corporate_accounts' in columns and {'account_code', 'account_name', 'active'} <= columns['corporate_accounts']:
            cur.execute('''SELECT account_code,account_name,active FROM public.corporate_accounts
                           WHERE account_code IN ('10100','40100') ORDER BY account_code''')
            lines.append('Key corporate accounts:')
            found = cur.fetchall()
            if found:
                lines.extend(f'  {code}: {name} ({"active" if active else "inactive"})' for code, name, active in found)
            else:
                lines.append('  Neither 10100 nor 40100 was found')
            lines.append('')

        if 'tier_account_mappings' in columns and 'tier' in columns['tier_account_mappings']:
            cur.execute('''SELECT tier,COUNT(*) FROM public.tier_account_mappings
                           GROUP BY tier ORDER BY tier''')
            lines.append('ERP mapping rules by tier:')
            counts = cur.fetchall()
            if counts:
                lines.extend(f'  Tier {tier}: {n} approved mappings' for tier, n in counts)
            else:
                lines.append('  No mapping rules found')
            lines.append('')

        if 'journal_batches' in columns and 'status' in columns['journal_batches']:
            cur.execute('SELECT status,COUNT(*) FROM public.journal_batches GROUP BY status ORDER BY status')
            lines.append('Manual journal batches by status:')
            lines.extend(f'  {status}: {n}' for status, n in cur.fetchall())
            lines.append('')

        if 'import_batches' in columns and 'status' in columns['import_batches']:
            cur.execute('SELECT status,COUNT(*) FROM public.import_batches GROUP BY status ORDER BY status')
            lines.append('Excel import batches by status:')
            lines.extend(f'  {status}: {n}' for status, n in cur.fetchall())
            lines.append('')

    lines += ['READ-ONLY: No accounts, balances, transactions, or schema were changed.',
              'Next: compare these counts with the original SQLite system before migrating anything.']
    return '\n'.join(lines)


def main():
    url = os.environ.get('ONELEDGER_DATABASE_URL', '').strip()
    if not url.startswith(('postgresql://', 'postgres://')):
        print('Missing ONELEDGER_DATABASE_URL. Load your existing backend/.env in the terminal first.')
        return 2
    try:
        # autocommit allows an explicit READ ONLY transaction, preventing accidental writes.
        with psycopg.connect(url, autocommit=True, connect_timeout=10) as conn:
            conn.execute('BEGIN READ ONLY')
            try:
                conn.execute("SET LOCAL statement_timeout = '15000ms'")
                print(build_inventory(conn))
            finally:
                conn.execute('ROLLBACK')
    except Exception as exc:
        # Avoid echoing connection-string details from psycopg's exception message.
        print(f'Inventory failed ({type(exc).__name__}). Check backend connectivity, credentials, and table access.')
        return 1
    return 0


if __name__ == '__main__':
    sys.exit(main())
