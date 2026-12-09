"""Corporate-only read-only intercompany balance reconciliation; no elimination authority."""
import os
import re
from .accounts import db
from .financial_statements import month_num
from .eliminations import enabled as adjustments_enabled

ENTITY=r'(?:992580|5090(?:0[1-9]|[1-4][0-9]|50))'
PAIR=re.compile(rf'(?:exceptions|{ENTITY}:{ENTITY})')

def enabled():
    return os.getenv('ONELEDGER_INTERCOMPANY_RECONCILIATION')=='1'

def validate(end,pair,offset,limit):
    month_num(end)
    if pair is not None and (not PAIR.fullmatch(pair) or (':' in pair and pair.split(':')[0]==pair.split(':')[1])):
        raise ValueError('Invalid reciprocal pair')
    if not 0<=offset<=10000000 or not 1<=limit<=100:
        raise ValueError('Invalid reconciliation pagination')

def report(actor,end,pair=None,offset=0,limit=25):
    validate(end,pair,offset,limit)
    with db() as c:
        c.execute('SET TRANSACTION ISOLATION LEVEL REPEATABLE READ, READ ONLY')
        query=('SELECT oneledger_draft_private.adjustment_reconciliation(%s,%s,%s,%s,%s) AS result' if adjustments_enabled() else
               'SELECT oneledger_draft_private.intercompany_reconciliation(%s,%s,%s,%s,%s) AS result')
        return c.execute(query,
                         (actor,end,pair,offset,limit)).fetchone()['result']
