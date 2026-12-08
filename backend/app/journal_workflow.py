import os
from .accounts import db
from . import journal_drafts

def enabled():
    return journal_drafts.enabled() and os.getenv('ONELEDGER_JOURNAL_WORKFLOW') == '1'

def queue(actor, entity):
    with db() as c:
        c.execute('SET TRANSACTION ISOLATION LEVEL REPEATABLE READ, READ ONLY')
        return c.execute('SELECT oneledger_draft_private.review_queue(%s,%s) AS result',
                         (actor,entity)).fetchone()['result']

def act(actor,payload):
    with db() as c:
        return c.execute('SELECT oneledger_draft_private.workflow(%s,%s,%s::uuid,%s,%s,%s,%s) AS result',
          (actor,payload.entity,payload.draft_key,payload.expected_revision,payload.action,
           payload.counterparty,payload.comment)).fetchone()['result']

def reverse(actor,payload):
    with db() as c:
        return c.execute('SELECT oneledger_draft_private.create_reversal(%s,%s,%s::uuid,%s::uuid,%s) AS result',
            (actor,payload.entity,payload.original_key,payload.new_key,payload.reversal_date)).fetchone()['result']

def review_count(actor):
    with db() as c:
        c.execute('SET TRANSACTION ISOLATION LEVEL REPEATABLE READ, READ ONLY')
        return c.execute('SELECT oneledger_draft_private.review_count(%s) AS result',(actor,)).fetchone()['result']

def partner_catalog(actor,entity):
    with db() as c:
        c.execute('SET TRANSACTION ISOLATION LEVEL REPEATABLE READ, READ ONLY')
        return c.execute('SELECT oneledger_draft_private.partner_catalog(%s,%s) AS result',(actor,entity)).fetchone()['result']

def partner_alias_add(actor,payload):
    with db() as c:
        return c.execute('SELECT oneledger_draft_private.partner_alias_add(%s,%s,%s,%s) AS result',
                         (actor,payload.origin_entity,payload.alias_code,payload.partner_entity)).fetchone()['result']
