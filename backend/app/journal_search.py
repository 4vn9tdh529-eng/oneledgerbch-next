from .accounts import db

def search(actor,entity,batch,creator,period,status,transaction,edit,offset,limit):
    with db() as c:
        c.execute('SET TRANSACTION ISOLATION LEVEL REPEATABLE READ, READ ONLY')
        return c.execute('SELECT oneledger_draft_private.search_journals(%s,%s,%s,%s,%s,%s,%s,%s,%s,%s) AS result',(actor,entity,batch,creator,period,status,transaction,edit,offset,limit)).fetchone()['result']

def lookup(actor,entity,kind,batch):
    with db() as c:
        c.execute('SET TRANSACTION ISOLATION LEVEL REPEATABLE READ, READ ONLY')
        return c.execute('SELECT oneledger_draft_private.journal_lookup(%s,%s,%s,%s) AS result',(actor,entity,kind,batch)).fetchone()['result']
