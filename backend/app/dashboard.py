"""Read-only dashboard summary from the existing statement data functions."""
from datetime import date
from . import financial_statements as f

EXPENSES=('cogs','operating_expenses','other_expenses','interest','tax')

def build(data,end=None,through=None):
    through=through or date.today().strftime('%Y-%m')
    f.month_num(through)
    if end is not None:
        f.month_num(end)
        if end!=through:
            raise ValueError('Dashboard snapshot must match requested period')
    available=[b['period'] for b in data['period_balances'] if b.get('period') and b['period']<=through]
    latest=max(available,default=None)
    end=end or latest or through
    main,_=f.validate('income','ytd',end,None)
    income=f.build(data,'income','ytd',main)
    out={'entity':data['entity'],'entity_name':data['entity_name'],'basis':data.get('basis','combined'),
         'end':end,'latest_activity_month':latest,'start':main[0],
         'blocked':income['blocked'],'complete':income['complete'],'warnings':income['warnings'],
         'has_history':bool(data['quality']['posted_rows']),'metrics':None,'months':[]}
    if income['blocked'] or not out['has_history']:
        return out
    def income_values(report):
        rows={row['label']:row['values'][0] for row in report['rows']}
        return rows['Total revenue'],rows['Net income (posted movement)']
    def net(sections,start,end):
        return sum(f.minor(a['debit'])-f.minor(a['credit']) for a in data['accounts']
                   if a['section'] in sections and start<=a['period']<=end)
    def values(report,start,end):
        revenue,income=income_values(report)
        expenses=net(EXPENSES,start,end)
        other=-net(('other_income',),start,end)
        # Exact cents, and fail closed if dashboard composition ever diverges from the statement.
        if f.minor(revenue)+other-expenses!=f.minor(income):
            raise RuntimeError('Dashboard income reconciliation failed')
        return {'revenue':revenue,'expenses':f.amount(expenses),'other_income':f.amount(other),'net_income':income}
    out['metrics']={**values(income,*main),'cash':f.amount(net(('cash',),'0001-01',end))}
    periods=set(available)
    for n in range(f.month_num(main[0]),f.month_num(end)+1):
        m=f.month_str(n)
        month=f.build(data,'income','monthly',(m,m))
        out['months'].append({'month':m,'has_activity':m in periods,**values(month,m,m)})
    return out

def report(actor,entity,end=None,basis='combined'):
    through=end or date.today().strftime('%Y-%m')
    f.month_num(through)
    with f.db() as connection:
        connection.execute('SET TRANSACTION ISOLATION LEVEL REPEATABLE READ, READ ONLY')
        query=('SELECT oneledger_draft_private.adjusted_financial_data(%s,%s,%s) AS result' if entity=='509000' and basis=='adjusted' else
               'SELECT oneledger_draft_private.combined_financial_data(%s,%s,%s) AS result' if entity=='509000' else
               'SELECT oneledger_draft_private.financial_data(%s,%s,%s) AS result')
        data=connection.execute(query,(actor,entity,through)).fetchone()['result']
        return build(data,end,through)
