"""Administrator ERP mapping reads and transactional approvals."""

import os
from datetime import datetime

import psycopg
from psycopg.rows import dict_row
from pydantic import BaseModel, ConfigDict, Field, field_validator

from .accounting import MappingTier
from .accounts import db
from .security import InvalidConfiguration


class Approval(BaseModel):
    model_config = ConfigDict(extra='forbid')
    source_code: str = Field(min_length=1, max_length=128)
    corporate_code: str = Field(min_length=1)
    expected_revision: int | None = Field(ge=0, le=9223372036854775807, strict=True)


    @field_validator('source_code', 'corporate_code')
    @classmethod
    def reject_null_bytes(cls, value: str):
        if '\x00' in value:
            raise ValueError('Account codes cannot contain a null character')
        return value


class ApprovalResult(BaseModel):
    source_code: str
    corporate_code: str
    revision: int
    approved_by: str
    approved_at: datetime


class DestinationSnapshot(BaseModel):
    corporate_code: str


class HistoryEvent(BaseModel):
    revision: int
    action: str
    actor: str
    occurred_at: datetime
    before_state: DestinationSnapshot | None
    after_state: DestinationSnapshot


def list_mappings(tier: int):
    with db() as connection:
        connection.execute('SET TRANSACTION READ ONLY')
        # Reading through the row JSON keeps this GET usable before the additive migration.
        rows = connection.execute('''
            SELECT m.source_code, m.corporate_code, a.account_name,
                   COALESCE((to_jsonb(m)->>'revision')::bigint, 0) AS revision,
                   to_jsonb(m)->>'approved_by' AS approved_by,
                   (to_jsonb(m)->>'approved_at')::timestamptz AS approved_at
            FROM public.tier_account_mappings m
            LEFT JOIN public.corporate_accounts a ON a.account_code = m.corporate_code
            WHERE m.tier = %s
            ORDER BY m.source_code
        ''', (tier,)).fetchall()
        enabled = False
        if os.getenv('ONELEDGER_MAPPING_DATABASE_URL'):
            enabled = connection.execute("""
                SELECT COALESCE((
                    SELECT has_function_privilege(r.oid, p.oid, 'EXECUTE')
                    FROM pg_roles r
                    JOIN pg_namespace n ON n.nspname = 'oneledger_mapping_private'
                    JOIN pg_proc p ON p.pronamespace = n.oid AND p.proname = 'approve_mapping'
                    WHERE r.rolname = 'oneledger_mapping_executor'
                ), false) AS enabled
            """).fetchone()['enabled']
    return MappingTier(
        mappings=rows,
        unverified_count=sum(row['revision'] == 0 for row in rows),
        approvals_enabled=enabled,
    )


def writer_db():
    url = os.getenv('ONELEDGER_MAPPING_DATABASE_URL')
    if not url:
        raise InvalidConfiguration('Mapping writer is unavailable')
    return psycopg.connect(url, row_factory=dict_row, connect_timeout=10, prepare_threshold=None)


def approve(tier: int, payload: Approval, actor: str):
    with writer_db() as connection:
        row = connection.execute('''
            SELECT oneledger_mapping_private.approve_mapping(
                %s::integer, %s::text, %s::text, %s::bigint, %s::text
            ) AS mapping
        ''', (tier, payload.source_code, payload.corporate_code, payload.expected_revision, actor)).fetchone()
    return row['mapping']


def history(tier: int, source_code: str):
    with writer_db() as connection:
        connection.execute('SET TRANSACTION READ ONLY')
        return connection.execute('''
            SELECT revision, action, actor, occurred_at, before_state, after_state
            FROM oneledger_mapping_private.mapping_audit
            WHERE tier = %s AND source_code = %s
            ORDER BY revision DESC
        ''', (tier, source_code)).fetchall()
