"""Read-only queries for the accounting reference pages."""

from datetime import datetime

from pydantic import BaseModel

from .accounts import db


class Subsidiary(BaseModel):
    subsidiary_id: str
    subsidiary_name: str | None
    erp_system: str | None
    erp_tier: int | None


class CorporateAccount(BaseModel):
    account_code: str
    account_name: str | None
    category: str | None
    active: bool
    normal_balance: str | None


class Mapping(BaseModel):
    source_code: str
    corporate_code: str
    account_name: str | None
    revision: int
    approved_by: str | None
    approved_at: datetime | None


class MappingTier(BaseModel):
    mappings: list[Mapping]
    unverified_count: int
    approvals_enabled: bool


def list_subsidiaries():
    with db() as connection:
        connection.execute('SET TRANSACTION READ ONLY')
        return connection.execute('''
            SELECT subsidiary_id, subsidiary_name, erp_system, erp_tier
            FROM public.subsidiaries ORDER BY subsidiary_id
        ''').fetchall()


def list_corporate_accounts():
    with db() as connection:
        connection.execute('SET TRANSACTION READ ONLY')
        return connection.execute('''
            SELECT account_code, account_name, category, active, normal_balance
            FROM public.corporate_accounts ORDER BY account_code
        ''').fetchall()


def journal_catalog(identity):
    from .journal_catalog import build_catalog
    from .security import access_for_identity
    with db() as connection:
        connection.execute('SET TRANSACTION ISOLATION LEVEL REPEATABLE READ, READ ONLY')
        return build_catalog(connection, identity, access_for_identity)
