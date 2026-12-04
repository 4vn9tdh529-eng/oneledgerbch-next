"""Require verified TLS and the Alpha 1 database identities before hosted startup."""

import os

import psycopg
from psycopg.conninfo import conninfo_to_dict


def verify_login(key: str, expected_role: str):
    dsn = os.getenv(key, '')
    try:
        options = conninfo_to_dict(dsn)
        # Supavisor addresses users as role.project_ref.
        configured_role = options.get('user', '').split('.', 1)[0]
        sslmode = options.get('sslmode', os.getenv('PGSSLMODE'))
        if not options.get('host') or configured_role != expected_role or sslmode != 'verify-full':
            raise SystemExit(f'{key} requires the {expected_role} login and sslmode=verify-full.')
        with psycopg.connect(dsn, connect_timeout=10, prepare_threshold=None) as connection:
            connection.execute('SET TRANSACTION READ ONLY')
            identity = connection.execute("""
                SELECT current_user, rolsuper, rolcreaterole, rolcreatedb, rolreplication, rolbypassrls
                FROM pg_roles WHERE rolname = current_user
            """).fetchone()
            if identity != (expected_role, False, False, False, False, False):
                raise SystemExit(f'{key} did not resolve to the expected restricted role.')
            if expected_role == 'oneledger_fastapi':
                connection.execute('SELECT revision FROM public.tier_account_mappings LIMIT 0')
                if os.getenv('VERCEL') == '1' or os.getenv('ONELEDGER_SHARED_RATE_LIMIT') == '1':
                    can_throttle = connection.execute("""
                        SELECT has_function_privilege(current_user,
                            'oneledger_rate_private.check_and_record(text,text)', 'EXECUTE')
                    """).fetchone()[0]
                    if not can_throttle:
                        raise SystemExit('Shared authentication throttling is required.')
            else:
                connection.execute('SELECT revision FROM oneledger_mapping_private.mapping_audit LIMIT 0')
                can_approve = connection.execute("""
                    SELECT has_function_privilege(current_user,
                        'oneledger_mapping_private.approve_mapping(integer,text,text,bigint,text)', 'EXECUTE')
                """).fetchone()[0]
                if not can_approve:
                    raise SystemExit('The mapping writer requires approval function execution.')
    except psycopg.Error:
        raise SystemExit(f'{key} failed its certificate or database capability check.') from None
    print(f'Alpha 1 startup verified {expected_role} over certificate-verified TLS.', flush=True)


def verify_release():
    if len(os.getenv('ONELEDGER_SESSION_SECRET', '')) < 32:
        raise SystemExit('ONELEDGER_SESSION_SECRET must be at least 32 characters.')
    verify_login('ONELEDGER_DATABASE_URL', 'oneledger_fastapi')
    verify_login('ONELEDGER_MAPPING_DATABASE_URL', 'oneledger_mapping_writer')


if __name__ == '__main__':
    verify_release()
