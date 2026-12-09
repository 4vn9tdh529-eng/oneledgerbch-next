"""Exact offline financial statement fixtures, API scope and genuine XLSX checks."""
import asyncio
import unittest
from copy import deepcopy
from io import BytesIO
from zipfile import ZipFile
from xml.etree import ElementTree as ET
from unittest.mock import patch
from app import financial_statements as f, statement_xlsx,main
from test_accounting_api import request

def fixture():
    data={'entity':'509004','entity_name':'Example','mode':'corporate',
          'quality':{'errors':0,'unknown_accounts':0,'inferred':0,'missing_source':0,'posted_rows':22,'closing_rows':0},
          'accounts':[],'cash':[],'period_balances':[{'period':'2025-12','net':'0'},{'period':'2026-01','net':'0'}]}
    def add(period,sec,code,name,d,c):
        data['accounts'].append(dict(period=period,section=sec,account_key='account:'+code,code=code,name=name,debit=str(d),credit=str(c)))
    add('2025-12','cash','10100','Cash',1000,0)
    add('2025-12','equity','30100','Capital',0,1000)
    for sec,code,name,d,c in [
        ('cash','10100','Cash',900,565),
        ('current_assets','10200','Receivables',200,0),
        ('current_assets','10400','Inventory',100,0),
        ('noncurrent_assets','11100','PPE',300,0),
        ('noncurrent_assets','11200','Accumulated depreciation',0,30),
        ('current_liabilities','20100','Payables',0,50),
        ('noncurrent_liabilities','21100','Debt',0,400),
        ('revenue','40100','Revenue',0,700),
        ('operating_expenses','50300','Rent',120,0),
        ('operating_expenses','50500','Depreciation',30,0),
        ('operating_expenses','50800','Fees',50,0),
        ('interest','51100','Interest',20,0),
        ('tax','51200','Tax',25,0),
    ]:add('2026-01',sec,code,name,d,c)
    for cls,d,c in [('operating',500,265),('investing',0,300),('financing',400,0)]:
        data['cash'].append({'period':'2026-01','cash_class':cls,'account_key':'account:10100','code':'10100','name':'Cash','debit':str(d),'credit':str(c),'n':2})
    return data

def statement(kind,mode,end='2026-01',compare=None,data=None):
    a,b=f.validate(kind,mode,end,compare)
    return f.build(data or fixture(),kind,mode,a,b)

def line(report,label):
    return next(r for r in report['rows'] if r['label']==label)

class FinancialStatementTests(unittest.TestCase):
    def test_income_and_balance(self):
        inc=statement('income','monthly')
        self.assertEqual(line(inc,'Total revenue')['values'],['700.00'])
        self.assertEqual(line(inc,'Net income (posted movement)')['values'],['455.00'])
        self.assertEqual(line(inc,'40100 — Revenue')['drills'][0]['start'],'2026-01')
        bs=statement('balance','asof',compare='2025-12')
        self.assertEqual(line(bs,'Total assets')['values'],['1905.00','1000.00','905.00','90.50'])
        self.assertEqual(line(bs,'Total liabilities')['values'][:2],['450.00','0.00'])
        self.assertEqual(line(bs,'Total equity')['values'][:2],['1455.00','1000.00'])
        self.assertEqual(line(bs,'Balance check (assets less liabilities and equity)')['values'][:2],['0.00','0.00'])
        self.assertIsNone(line(bs,'Total liabilities')['values'][3])
    def test_cash_and_equity(self):
        cf=statement('cashflow','monthly')
        self.assertEqual(line(cf,'Net operating activities')['values'],['235.00'])
        self.assertEqual(line(cf,'Net investing activities')['values'],['-300.00'])
        self.assertEqual(line(cf,'Net financing activities')['values'],['400.00'])
        self.assertEqual(line(cf,'Net change in cash')['values'],['335.00'])
        self.assertEqual(line(cf,'Ending cash')['values'],['1335.00'])
        self.assertEqual(line(cf,'Cash reconciliation difference')['values'],['0.00'])
        eq=statement('equity','ytd')
        self.assertEqual(line(eq,'Total equity')['values'],['1000.00','455.00','1455.00'])
        self.assertEqual(line(eq,'Roll-forward difference')['values'],['0.00','0.00','0.00'])
    def test_trailing_and_periods(self):
        t=statement('trailing','trailing')
        self.assertEqual(len(t['columns']),13)
        self.assertEqual(t['columns'][0],'2025-02')
        self.assertEqual(line(t,'Net income (posted movement)')['values'][-2:],['455.00','455.00'])
        self.assertEqual(f.window('quarterly','2026-06'),('2026-04','2026-06'))
        self.assertEqual(f.window('annual','2026-12'),('2026-01','2026-12'))
        for args in [('equity','monthly','2026-01',None),('income','quarterly','2026-01',None),('cashflow','annual','2026-01',None),('income','ytd','2026-01','2025-02'),('trailing','trailing','0001-01',None),('income','monthly','2026-01','2026-01')]:
            with self.subTest(args=args),self.assertRaises(ValueError):f.validate(*args)
    def test_integrity_and_unknown_cash(self):
        for key in ('errors','unknown_accounts'):
            data=fixture();data['quality'][key]=1
            report=statement('income','monthly',data=data)
            self.assertTrue(report['blocked']);self.assertEqual(report['rows'],[])
        data=fixture();data['period_balances'][0]['net']='0.01'
        self.assertTrue(statement('balance','asof',data=data)['blocked'])
        data=fixture();data['cash'][0]['cash_class']='unclassified'
        report=statement('cashflow','monthly',data=data)
        self.assertFalse(report['complete']);self.assertEqual(line(report,'Cash reconciliation difference')['values'],['0.00'])
    def test_xlsx_is_valid_zip_xml_and_not_formula(self):
        report=statement('balance','asof',compare='2025-12')
        report['entity_name']='=1+1 & <unsafe>'
        with ZipFile(BytesIO(statement_xlsx.workbook(report))) as z:
            self.assertIsNone(z.testzip())
            self.assertIn('[Content_Types].xml',z.namelist())
            for path in z.namelist():ET.fromstring(z.read(path))
            ns={'s':statement_xlsx.NS}
            sheet=ET.fromstring(z.read('xl/worksheets/sheet1.xml'))
            self.assertFalse(sheet.findall('.//s:f',ns))
            self.assertIn('1905.00',[v.text for v in sheet.findall('.//s:v',ns)])
            self.assertIn('0.905',[v.text for v in sheet.findall('.//s:v',ns)])
    def test_api_scope(self):
        path='/api/v1/accounting/financial-statements'
        q=b'entity=509004&kind=income&mode=monthly&end=2026-01'
        with patch.object(main,'get_identity',return_value={'username':'test','role':'viewer','entities':['509024']}),patch.object(f,'enabled',return_value=True),patch.object(f,'report') as report:
            self.assertEqual(asyncio.run(request(path,query=q,authenticated=False))[0],401)
            self.assertEqual(asyncio.run(request(path,query=q))[0],403)
            self.assertEqual(asyncio.run(request(path,query=q.replace(b'509004',b'509000')))[0],403)
            report.assert_not_called()
        with patch.object(main,'get_identity',return_value={'username':'test','role':'viewer','entities':['509004']}),patch.object(f,'enabled',return_value=True),patch.object(f,'report',return_value={'rows':[]}) as report:
            self.assertEqual(asyncio.run(request(path,query=q)),(200,{'rows':[]}))
            report.assert_called_once_with('test','509004','income','monthly','2026-01',None)

    def test_combined_pre_elimination_warning_and_blocking(self):
        data=fixture()
        data['entity']='509000'
        data['quality']['intercompany_rows']=2
        report=statement('income','monthly',data=data)
        self.assertFalse(report['complete'])
        self.assertFalse(report['blocked'])
        self.assertIn('before eliminations',report['title'])
        self.assertTrue(any('2 intercompany-related' in w for w in report['warnings']))
        self.assertEqual(line(report,'Net income (posted movement)')['values'],['455.00'])
        data['period_balances'].extend([{'entity_id':'509001','period':'2026-01','net':'0.01'},{'entity_id':'509002','period':'2026-01','net':'-0.01'}])
        self.assertTrue(statement('balance','asof',data=data)['blocked'])

    def test_combined_feature_gate(self):
        path='/api/v1/accounting/financial-statements'
        q=b'entity=509000&kind=income&mode=monthly&end=2026-01'
        identity={'username':'test','role':'viewer','entities':['992580']}
        with patch.object(main,'get_identity',return_value=identity),patch.object(f,'enabled',return_value=True),patch.object(f,'combined_enabled',return_value=False),patch.object(f,'report') as report:
            self.assertEqual(asyncio.run(request(path,query=q))[0],503)
            report.assert_not_called()
        with patch.object(main,'get_identity',return_value=identity),patch.object(f,'enabled',return_value=True),patch.object(f,'combined_enabled',return_value=True),patch.object(f,'report',return_value={'rows':[]}) as report:
            self.assertEqual(asyncio.run(request(path,query=q)),(200,{'rows':[]}))
            report.assert_called_once_with('test','509000','income','monthly','2026-01',None)
