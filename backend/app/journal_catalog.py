"""Read-only journal account catalog, using the existing server identity boundary."""
from typing import Callable


def build_catalog(connection, identity: dict, can_access: Callable) -> dict:
    """Only return entity/account data allowed by the server-validated identity.

    The caller supplies the existing access_for_identity function, never a
    browser-provided role or authorization callback. No ledger reads or writes.
    """
    role = identity.get('role')
    assigned = identity.get('entities', [])
    corporate = role == 'admin' or '992580' in assigned
    mode = 'corporate' if corporate else 'local'
    result = {'mode': mode, 'can_edit': role in ('admin', 'accountant'),
              'entities': [], 'catalogs': {}}
    allowed = [code for code in ['992580', *(str(i) for i in range(509001, 509051))]
               if can_access(identity, code)]
    if not allowed:
        return result
    entities = connection.execute('''
        SELECT subsidiary_id, subsidiary_name, erp_tier
        FROM public.subsidiaries WHERE subsidiary_id = ANY(%s)
        ORDER BY subsidiary_id
    ''', (allowed,)).fetchall()
    tiers = set()
    for row in entities:
        if row['subsidiary_id'] not in allowed:
            continue
        tier = row['erp_tier']
        key = 'corporate' if corporate else (f'tier-{tier}' if tier in (1, 2, 3, 4) else None)
        if not corporate and key is not None:
            tiers.add(tier)
        result['entities'].append({'entity_id': row['subsidiary_id'],
                                   'name': row['subsidiary_name'], 'catalog_key': key})
    if not result['entities']:
        return result
    if corporate:
        rows = connection.execute('''
            SELECT account_code AS code, account_name AS name
            FROM public.corporate_accounts WHERE active = 1 ORDER BY account_code
        ''').fetchall()
        result['catalogs']['corporate'] = [{'code': r['code'], 'name': r['name']} for r in rows]
    elif tiers:
        for tier in sorted(tiers):
            result['catalogs'][f'tier-{tier}'] = []
        rows = connection.execute('''
            SELECT m.tier, m.source_code AS code, a.account_name AS name
            FROM public.tier_account_mappings m
            JOIN public.corporate_accounts a ON a.account_code = m.corporate_code
            WHERE m.tier = ANY(%s) AND m.revision > 0
              AND m.approved_by IS NOT NULL AND m.approved_at IS NOT NULL
              AND a.active = 1 ORDER BY m.tier, m.source_code
        ''', (sorted(tiers),)).fetchall()
        for row in rows:
            key = f"tier-{row['tier']}"
            if key in result['catalogs']:
                result['catalogs'][key].append({'code': row['code'], 'name': row['name']})
    return result
