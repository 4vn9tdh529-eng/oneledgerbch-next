"""Persistent CSV stage and posting adapters. Inputs come from authenticated sessions."""
from psycopg.types.json import Jsonb
from .accounts import db
from .import_preview import preview

def stage(identity,entity,period,filename,raw):
    snapshot=preview(identity,entity,period,raw,internal=True)
    with db() as c:
        return c.execute('SELECT oneledger_import_private.stage(%s,%s,%s,%s,%s,%s) AS result',
            (identity['username'],entity,period,filename,raw,Jsonb(snapshot))).fetchone()['result']

def read(actor,entity,batch):
    with db() as c:
        c.execute('SET TRANSACTION READ ONLY')
        return c.execute('SELECT oneledger_import_private.read_batches(%s,%s,%s) AS result',(actor,entity,batch)).fetchone()['result']

def act(actor,entity,batch,revision,action,comment):
    with db() as c:
        return c.execute('SELECT oneledger_import_private.act(%s,%s,%s,%s,%s,%s) AS result',
          (actor,entity,batch,revision,action,comment)).fetchone()['result']
