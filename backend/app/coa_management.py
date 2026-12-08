import os
from .accounts import db

def enabled():
    return os.getenv('ONELEDGER_COA_MANAGEMENT') == '1'

def list_accounts(actor):
    with db() as c:
        c.execute('SET TRANSACTION READ ONLY')
        return c.execute('SELECT oneledger_draft_private.coa_list(%s) AS result',(actor,)).fetchone()['result']

def save(actor,payload):
    with db() as c:
        return c.execute('SELECT oneledger_draft_private.coa_save(%s,%s,%s,%s,%s,%s,%s,%s) AS result',
         (actor,payload.code,payload.expected_revision,payload.name,payload.category,payload.normal_balance,
          payload.active,payload.intercompany)).fetchone()['result']
