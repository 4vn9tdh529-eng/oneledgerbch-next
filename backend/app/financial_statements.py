"""Phase 9 financial statements, exact integer cents and server-side authorization."""
import os
import re
from collections import defaultdict
from decimal import Decimal, localcontext, ROUND_HALF_UP
from .accounts import db

TITLES={'income':'Income Statement','balance':'Balance Sheet','trailing':'Trailing 12 Months Income Statement','cashflow':'Statement of Cash Flows','equity':'Statement of Changes in Equity'}
MODES={'income':{'monthly','quarterly','ytd','annual'},'balance':{'asof'},'trailing':{'trailing'},'cashflow':{'monthly','quarterly','ytd','annual'},'equity':{'quarterly','ytd','annual'}}
PNL=('revenue','other_revenue','other_income','cogs','operating_expenses','other_expenses','interest','tax')
ASSETS=('cash','current_assets','noncurrent_assets','other_assets')
LIABILITIES=('current_liabilities','noncurrent_liabilities','other_liabilities')

def enabled():
    return os.getenv('ONELEDGER_FINANCIAL_STATEMENTS')=='1'

def combined_enabled():
    return os.getenv('ONELEDGER_COMBINED_REPORTING')=='1'

def month_num(s):
    if not isinstance(s,str) or not re.fullmatch(r'[0-9]{4}-(0[1-9]|1[0-2])',s) or s[:4]=='0000':
        raise ValueError('Enter a valid month')
    return (int(s[:4])-1)*12+int(s[5:])-1

def month_str(n):
    if not 0<=n<9999*12:
        raise ValueError('Period outside supported calendar')
    return f'{n//12+1:04d}-{n%12+1:02d}'

def window(mode,end):
    n=month_num(end)
    if mode=='quarterly':
        if n%3!=2: raise ValueError('Quarter must end in March, June, September or December')
        start=n-2
    elif mode=='annual':
        if n%12!=11: raise ValueError('Annual statements end in December')
        start=n-11
    elif mode=='ytd': start=n-n%12
    elif mode=='trailing': start=n-11
    elif mode=='asof': start=0
    elif mode=='monthly': start=n
    else: raise ValueError('Invalid report period')
    return month_str(start),end

def validate(kind,mode,end,compare):
    if kind not in MODES or mode not in MODES[kind]:
        raise ValueError('Invalid statement and period combination')
    main=window(mode,end)
    other=None
    if compare:
        if kind not in ('income','balance'):
            raise ValueError('Comparison is available for Income Statement and Balance Sheet')
        if compare==end: raise ValueError('Choose a different comparison period')
        other=window(mode,compare)
        if mode=='ytd' and end[5:]!=compare[5:]:
            raise ValueError('YTD comparison must end in the same calendar month')
    return main,other

def minor(s):
    m=re.fullmatch(r'(-?)([0-9]+)(?:\.([0-9]+))?',str(s))
    if not m or any(c!='0' for c in (m[3] or '')[2:]):
        raise ValueError('Invalid ledger amount')
    return (-1 if m[1] else 1)*(int(m[2])*100+int(((m[3] or '')+'00')[:2]))

def amount(n):
    return ('-' if n<0 else '')+str(abs(n)//100)+'.'+f'{abs(n)%100:02d}'

def percent(current,previous):
    if not previous: return None
    with localcontext() as ctx:
        ctx.prec=max(40,len(str(abs(current)))+len(str(abs(previous)))+10)
        return str((Decimal(current-previous)*100/Decimal(abs(previous))).quantize(Decimal('0.01'),rounding=ROUND_HALF_UP))

def report(actor,entity,kind,mode,end,compare=None,basis='combined'):
    main,other=validate(kind,mode,end,compare)
    with db() as c:
        c.execute('SET TRANSACTION ISOLATION LEVEL REPEATABLE READ, READ ONLY')
        query=('SELECT oneledger_draft_private.adjusted_financial_data(%s,%s,%s) AS result' if entity=='509000' and basis=='adjusted' else
               'SELECT oneledger_draft_private.combined_financial_data(%s,%s,%s) AS result' if entity=='509000' else
               'SELECT oneledger_draft_private.financial_data(%s,%s,%s) AS result')
        data=c.execute(query,(actor,entity,max(end,compare or end))).fetchone()['result']
    return build(data,kind,mode,main,other)

def detail(actor,entity,start,end,section,account,side,offset,limit,basis='combined'):
    month_num(start);month_num(end)
    if start>end: raise ValueError('Invalid drill-down dates')
    with db() as c:
        c.execute('SET TRANSACTION ISOLATION LEVEL REPEATABLE READ, READ ONLY')
        query=('SELECT oneledger_draft_private.adjusted_financial_detail(%s,%s,%s,%s,%s,%s,%s,%s,%s) AS result' if entity=='509000' and basis=='adjusted' else
               'SELECT oneledger_draft_private.combined_financial_detail(%s,%s,%s,%s,%s,%s,%s,%s,%s) AS result' if entity=='509000' else
               'SELECT oneledger_draft_private.financial_detail(%s,%s,%s,%s,%s,%s,%s,%s,%s) AS result')
        return c.execute(query,
          (actor,entity,start,end,section,account,side,offset,limit)).fetchone()['result']

def build(data,kind,mode,main,other=None):
    start,end=main
    quality=data['quality']
    warnings=[]
    out={'entity':data['entity'],'entity_name':data['entity_name'],'mode':data['mode'],'kind':kind,'period_mode':mode,
        'title':TITLES[kind],'start':start,'end':end,'comparison_end':other[1] if other else None,
        'columns':[],'rows':[],'warnings':warnings,'complete':True,'blocked':False}
    if data['entity']=='509000':
        adjusted=data.get('basis')=='adjusted'
        out['basis']='adjusted' if adjusted else 'combined'
        out['complete']=False
        if adjusted:
            out['title']='Consolidation worksheet — '+TITLES[kind]+' (after approved adjustments)'
            warnings.append('Provisional group worksheet: only independently approved elimination journals through the reporting period are included. Ownership, acquisition-date investment/equity, noncontrolling interests, unrealized profits and internal cash flow classification require supporting evidence and review; no automatic completion is asserted.')
            warnings.append(f"{quality.get('adjustment_rows',0)} approved adjustment lines included. {quality.get('intercompany_rows',0)} original related ledger lines retained for lineage; reconcile outstanding transactions separately.")
        else:
            out['title']='Combined '+TITLES[kind]+' (before eliminations)'
            warnings.append('Combined posted history for Corporate HQ and 50 operating subsidiaries, before eliminations. Not consolidated financial statements: ownership, investment, noncontrolling interests and intercompany eliminations are not applied.')
            if quality.get('intercompany_rows',0):
                warnings.append(f"{quality['intercompany_rows']} intercompany-related ledger lines through the reporting end remain included; no automatic offset or elimination has been made.")
    if quality['errors'] or quality['unknown_accounts']:
        out['blocked']=True;out['complete']=False
        warnings.append('Statements withheld: invalid ledger rows or missing historical account classification. Correct the underlying records.')
        return out
    if any(minor(b['net'])!=0 for b in data['period_balances']):
        out['blocked']=True;out['complete']=False
        warnings.append('Statements withheld: posted debit and credit movements do not reconcile by accounting month.')
        return out
    if quality['inferred']: warnings.append(f"{quality['inferred']} historical lines use a month inferred from their transaction date.")
    if quality['missing_source'] and data['mode']=='local':
        warnings.append(f"{quality['missing_source']} historical lines have no local source code. They are separately labeled.")
        out['complete']=False
    warnings.append('Based on available posted history only; draft/review entries are excluded. Opening balances and completeness of imported history are not certified.')
    if not quality['posted_rows']:
        warnings.append('No posted history through the selected period. Zero balances are not evidence of a complete ledger.')
        out['complete']=False
    if kind in ('income','trailing','equity'):
        warnings.append('No explicit closing-entry metadata is available; profit / loss uses net posted account movement for the selected periods.')
    if quality['closing_rows'] and kind in ('income','trailing','equity'):
        warnings.append('Potential closing or retained-earnings adjustment entries found. Without explicit closing metadata, income and equity movements are shown as posted and may include closing transfers.')
        out['complete']=False
    accounts=data['accounts']
    if kind=='trailing':
        spans=[(month_str(n),month_str(n)) for n in range(month_num(start),month_num(end)+1)]
        spans.append(main)
        out['columns']=[s[1] for s in spans[:-1]]+['T-12 Total']
    elif kind=='equity':
        spans=[('0001-01',month_str(month_num(start)-1)) if month_num(start)>0 else None,main,('0001-01',end)]
        out['columns']=['Opening balance','Period movement','Ending balance']
    elif kind=='cashflow':
        spans=[main];out['columns']=[start+' to '+end]
    else:
        spans=[main]+([other] if other else [])
        out['columns']=[('As of '+s[1] if kind=='balance' else s[0]+' to '+s[1]) for s in spans]
        if other: out['columns']+=['Variance $','Variance %']
    def total(section_set,span):
        if span is None:return 0
        return sum(minor(a['debit'])-minor(a['credit']) for a in accounts if a['section'] in section_set and span[0]<=a['period']<=span[1])
    def totals(section_set,sign=1):return [sign*total(section_set,s) for s in spans]
    def add(label,values=None,style='normal',drills=None):
        vals=[amount(n) for n in values] if values is not None else [None]*len(spans)
        refs=drills if drills is not None else [None]*len(spans)
        if other and kind in ('income','balance'):
            vals+=([amount(values[0]-values[1]),percent(values[0],values[1])] if values is not None else [None,None])
            refs=refs+[None,None]
        out['rows'].append({'label':label,'values':vals,'style':style,'drills':refs})
    def drill(section,key,span,side='net'):
        if span is None:return None
        return {'section':section,'account':key,'start':span[0],'end':span[1],'side':side}
    def account_lines(section,sign=1):
        selected=[a for a in accounts if a['section']==section and any(s and s[0]<=a['period']<=s[1] for s in spans)]
        grouped=defaultdict(list)
        for a in selected:grouped[a['account_key']].append(a)
        for key,rows in sorted(grouped.items()):
            names={a['name'] for a in rows}
            name=next(iter(names)) if len(names)==1 else 'Multiple historical account names'
            label=(rows[0]['code'] or 'Unclassified source')+' — '+name
            vals=[sign*sum(minor(a['debit'])-minor(a['credit']) for a in rows if s and s[0]<=a['period']<=s[1]) for s in spans]
            add(label,vals,drills=[drill(section,key,s) for s in spans])
    def heading(s):add(s,style='heading')
    def combine(*series):return [sum(ns) for ns in zip(*series)]
    def negative(series):return [-n for n in series]
    if kind in ('income','trailing'):
        heading('Revenue');account_lines('revenue',-1);account_lines('other_revenue',-1)
        revenue=totals(('revenue','other_revenue'),-1);add('Total revenue',revenue,'subtotal')
        heading('Cost of goods sold');account_lines('cogs');cogs=totals(('cogs',));add('Total cost of goods sold',cogs,'subtotal')
        gross=combine(revenue,negative(cogs));add('Gross profit',gross,'total')
        heading('Operating and other expenses');account_lines('operating_expenses');account_lines('other_expenses')
        expenses=totals(('operating_expenses','other_expenses'));add('Total operating and other expenses',expenses,'subtotal')
        profit=combine(gross,negative(expenses));add('Income before other income, interest and tax',profit,'subtotal')
        heading('Other income and expense');account_lines('other_income',-1);account_lines('interest')
        pretax=combine(profit,totals(('other_income',),-1),negative(totals(('interest',))))
        add('Income before income tax',pretax,'subtotal');account_lines('tax')
        add('Net income (posted movement)',combine(pretax,negative(totals(('tax',)))),'total')
    elif kind=='balance':
        heading('Assets')
        for sec,title in [('cash','Cash and cash equivalents'),('current_assets','Other current assets'),('noncurrent_assets','Noncurrent assets'),('other_assets','Other assets — maturity not classified')]:
            heading(title);account_lines(sec)
        assets=totals(ASSETS);add('Total assets',assets,'total')
        heading('Liabilities')
        for sec,title in [('current_liabilities','Current liabilities'),('noncurrent_liabilities','Noncurrent liabilities'),('other_liabilities','Other liabilities — maturity not classified')]:
            heading(title);account_lines(sec,-1)
        liabilities=totals(LIABILITIES,-1);add('Total liabilities',liabilities,'total')
        heading('Equity');account_lines('equity',-1)
        pnl=totals(PNL,-1);add('Cumulative unclosed profit / loss',pnl)
        equity=combine(totals(('equity',),-1),pnl);add('Total equity',equity,'subtotal')
        le=combine(liabilities,equity);add('Total liabilities and equity',le,'total')
        add('Balance check (assets less liabilities and equity)',combine(assets,negative(le)),'check')
        if any(totals(('other_assets',))) or any(totals(('other_liabilities',))):
            warnings.append('New asset/liability codes without a maturity classification are separately presented.')
    elif kind=='equity':
        heading('Equity accounts (credit less debit)');account_lines('equity',-1)
        pnl=totals(PNL,-1);add('Unclosed profit / loss',pnl)
        eq=combine(totals(('equity',),-1),pnl);add('Total equity',eq,'total')
        add('Roll-forward difference',[0,0,eq[0]+eq[1]-eq[2]],'check')
        warnings.append('Equity movements are shown by posted account, not assumed to be contributions, dividends or closing transfers. No separate classification of those events is available.')
    elif kind=='cashflow':
        warnings.append('Direct cash-account movements use the designated cash and cash equivalents account in the seeded chart. Additional cash accounts require explicit classification. Categories use balanced source transaction counterpart accounts; mixed, intercompany, legacy or ambiguous groups remain unclassified.')
        begin=total(('cash',),('0001-01',month_str(month_num(start)-1))) if month_num(start)>0 else 0
        endcash=total(('cash',),('0001-01',end))
        net=0
        for cls,title in [('operating','Operating activities'),('investing','Investing activities'),('financing','Financing activities'),('unclassified','Unclassified cash movements'),('transfer','Internal cash transfers')]:
            rows=[x for x in data['cash'] if x['cash_class']==cls and start<=x['period']<=end]
            heading(title);subtotal=0
            grouped=defaultdict(list)
            for row in rows:grouped[row['account_key']].append(row)
            for key,group in sorted(grouped.items()):
                name=(group[0]['code'] or 'Unclassified source')+' — cash'
                for side,sign,desc in [('debit',1,'receipts'),('credit',-1,'payments')]:
                    val=sign*sum(minor(x[side]) for x in group)
                    if val:add(name+' — '+desc,[val],drills=[drill('cf_'+cls,key,main,side)])
                    subtotal+=val
            add('Net '+title.lower(),[subtotal],'subtotal');net+=subtotal
            if cls=='unclassified' and rows:
                out['complete']=False
                warnings.append('Unclassified cash activity exists. Operating, investing and financing subtotals are provisional; total cash movement still reconciles.')
        add('Net change in cash',[net],'total');add('Beginning cash',[begin]);add('Ending cash',[endcash],'total')
        add('Cash reconciliation difference',[begin+net-endcash],'check')
    return out
