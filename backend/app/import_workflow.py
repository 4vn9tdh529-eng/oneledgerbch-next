"""Persistent CSV stage and posting adapters. Inputs come from authenticated sessions."""
from psycopg.types.json import Jsonb
from .accounts import db
from .import_preview import preview

def stage(identity,entity,period,filename,raw):
    snapshot=preview(identity,entity,period,raw,internal=True)
    with db() as c:
        return c.execute('SELECT oneledger_import_private.stage(%s,%s,%s,%s,%s,%s) AS result',
            (identity['username'],entity,period,filename,raw,Jsonb(snapshot))).fetchone()['result']

def read(actor,entity,batch,offset=0,limit=100,review=False):
    with db() as c:
        c.execute('SET TRANSACTION READ ONLY')
        return c.execute('SELECT oneledger_import_private.read_batches(%s,%s,%s,%s,%s,%s) AS result',(actor,entity,batch,offset,limit,review)).fetchone()['result']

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

def correct(identity,entity,batch,group,revision,lines,comment):
    import csv
    import io
    from .import_validation import ImportFormatError
    detail=read(identity['username'],entity,batch)
    if not detail or not detail[0]['own']:
        raise PermissionError('Owned batch required')
    original=next((g for g in detail[0]['groups'] if g['group_no']==group),None)
    if not original or original['revision']!=revision or original['status'] not in ('draft','blocked','rejected'):
        raise ImportFormatError('Transaction is no longer editable; refresh')
    if len(lines)!=len(original['rows']):
        raise ImportFormatError('Source line count cannot change')
    keys=['transaction_id','subsidiary_id','account_code','debit_amount','credit_amount','transaction_date','notes','intercompany_flag','counterparty_id']
    buffer=io.StringIO(newline='')
    writer=csv.DictWriter(buffer,fieldnames=keys)
    writer.writeheader()
    for line in lines:
        writer.writerow({'transaction_id':original['transaction_id'],'subsidiary_id':entity,**line})
    snap=preview(identity,entity,detail[0]['period'],buffer.getvalue().encode(),internal=True)
    if not snap['validation_passed']:
        raise ImportFormatError('Correction must be balanced, mapped and have valid dates and partners: '+', '.join(sorted({i['code'] for i in snap['issues']})))
    for row,old in zip(snap['rows'],original['rows']):
        row['source_line']=old['source_line']
    with db() as c:
        return c.execute('SELECT oneledger_import_private.correct_group(%s,%s,%s,%s,%s,%s,%s) AS result',
            (identity['username'],entity,batch,group,revision,Jsonb(snap),comment)).fetchone()['result']
