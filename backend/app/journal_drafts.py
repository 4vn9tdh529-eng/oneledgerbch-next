"""Database-backed draft adapter, feature-gated until migration rehearsal."""
import os
from psycopg.types.json import Jsonb
from .accounts import db
from .draft_models import DraftSave, DraftDiscard


def enabled():
    return os.getenv('ONELEDGER_PERSISTENT_DRAFTS') == '1'


def read(actor, entity, key):
    with db() as c:
        c.execute('SET TRANSACTION ISOLATION LEVEL REPEATABLE READ, READ ONLY')
        return c.execute(
            'SELECT oneledger_draft_private.read_drafts(%s,%s,%s::uuid) AS result',
            (actor, entity, key)).fetchone()['result']


def save(actor, payload: DraftSave):
    with db() as c:
        if payload.line_partner_mode:
            return c.execute('SELECT oneledger_draft_private.save_draft_rows(%s,%s,%s::uuid,%s,%s,%s,%s,%s) AS result',
                (actor,payload.entity,payload.draft_key,payload.expected_revision,payload.posting_month,payload.description,
                 Jsonb([line.model_dump() for line in payload.lines]),payload.manual_intercompany)).fetchone()['result']
        if payload.manual_intercompany is not None:
            return c.execute('SELECT oneledger_draft_private.save_draft_partner(%s,%s,%s::uuid,%s,%s,%s,%s,%s,%s) AS result',
                (actor,payload.entity,payload.draft_key,payload.expected_revision,payload.posting_month,payload.description,
                 Jsonb([line.model_dump(exclude={'partner_entity'}) for line in payload.lines]),payload.manual_intercompany,payload.partner_entity)).fetchone()['result']
        return c.execute(
            'SELECT oneledger_draft_private.save_draft(%s,%s,%s::uuid,%s,%s,%s,%s) AS result',
            (actor, payload.entity, payload.draft_key, payload.expected_revision, payload.posting_month,
             payload.description, Jsonb([line.model_dump(exclude={'partner_entity'}) for line in payload.lines]))).fetchone()['result']


def discard(actor, payload: DraftDiscard):
    with db() as c:
        return c.execute(
            'SELECT oneledger_draft_private.discard_draft(%s,%s,%s::uuid,%s) AS result',
            (actor, payload.entity, payload.draft_key, payload.expected_revision)).fetchone()['result']
