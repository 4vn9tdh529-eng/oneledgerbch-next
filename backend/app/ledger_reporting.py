"""Read-only ledger and trial balance using the same posted transaction source."""
import os
from .accounts import db

def enabled():
    return os.getenv('ONELEDGER_LEDGER_REPORTING') == '1'

def report(actor, entity, period, account, offset, limit):
    with db() as c:
        c.execute('SET TRANSACTION ISOLATION LEVEL REPEATABLE READ, READ ONLY')
        return c.execute(
            'SELECT oneledger_draft_private.ledger_report(%s,%s,%s,%s,%s,%s) AS result',
            (actor,entity,period,account,offset,limit)).fetchone()['result']
