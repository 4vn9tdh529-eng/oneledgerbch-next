"""Persistent CSV stage and posting adapters. Inputs come from authenticated sessions."""
from psycopg.types.json import Jsonb
from .accounts import db
from .import_preview import preview

def stage(identity,entity,period,filename,raw):
    snapshot=preview(identity,entity,period,raw,internal=True)
    with db() as c:
        return c.execute('SELECT oneledger_import_private.stage(%s,%s,%s,%s,%s,%s) AS result',
            (identity['username'],entity,period,filename,raw,Jsonb(snapshot))).fetchone()['result']

def read(actor,entity,batch,offset=0):
    with db() as c:
        c.execute('SET TRANSACTION READ ONLY')
        return c.execute('SELECT oneledger_import_private.read_batches(%s,%s,%s,%s) AS result',(actor,entity,batch,offset)).fetchone()['result']

def act(actor,entity,batch,revision,action,comment,group=None):
    with db() as c:
        return c.execute('SELECT oneledger_import_private.act(%s,%s,%s,%s,%s,%s,%s) AS result',
          (actor,entity,batch,revision,action,comment,group)).fetchone()['result']

def review_count(actor):
    with db() as c:
        c.execute('SET TRANSACTION READ ONLY')
        return c.execute('SELECT oneledger_import_private.review_count(%s) AS result',(actor,)).fetchone()['result']

def source(actor,entity,batch,offset):
    with db() as c:
        c.execute('SET TRANSACTION READ ONLY')
        return c.execute('SELECT oneledger_import_private.source_batch(%s,%s,%s,%s) AS result',(actor,entity,batch,offset)).fetchone()['result']

def reverse(actor,entity,batch,transaction_id,new_key,reversal_date):
    with db() as c:
        return c.execute('SELECT oneledger_import_private.create_reversal(%s,%s,%s,%s,%s::uuid,%s) AS result',
            (actor,entity,batch,transaction_id,new_key,reversal_date)).fetchone()['result']
