"""Minimal standards-based XLSX export. Inline strings prevent spreadsheet formula injection."""
from io import BytesIO
from zipfile import ZipFile, ZIP_DEFLATED
from xml.sax.saxutils import escape
import re

NS='http://schemas.openxmlformats.org/spreadsheetml/2006/main'
REL='http://schemas.openxmlformats.org/package/2006/relationships'
OFF='http://schemas.openxmlformats.org/officeDocument/2006/relationships'
CT='http://schemas.openxmlformats.org/package/2006/content-types'

def text(value):
    return escape(re.sub(r'[^\x09\x0a\x0d\x20-\ud7ff\ue000-\ufffd\U00010000-\U0010ffff]','',str(value)))

def col(n):
    s=''
    while n:
        n,k=divmod(n-1,26);s=chr(65+k)+s
    return s

def workbook(report):
    rows=[]
    def string_cell(ref,value,style=0):
        return f'<c r="{ref}" s="{style}" t="inlineStr"><is><t xml:space="preserve">{text(value)}</t></is></c>'
    def row(items,style=0,numeric=False,percent_last=False):
        index=len(rows)+1
        cells=[]
        for i,v in enumerate(items,1):
            if v is None:continue
            ref=col(i)+str(index)
            if numeric and i>1 and re.fullmatch(r'-?[0-9]+\.[0-9]{2}',str(v)):
                # Excel cannot preserve >15 significant digits. Keep exact text in that case.
                digits=str(v).replace('-','').replace('.','').lstrip('0')
                if len(digits)<=15:
                    s=6 if percent_last and i==len(items) else (5 if style in (2,3) else 4)
                    if s==6:
                        from decimal import Decimal
                        v=str(Decimal(v)/100)
                    cells.append(f'<c r="{ref}" s="{s}"><v>{v}</v></c>');continue
            cells.append(string_cell(ref,v,style))
        rows.append(f'<row r="{index}">'+''.join(cells)+'</row>')
    row([report['title']],3)
    row([report['entity']+' — '+(report['entity_name'] or '')])
    row(['Period: '+report['start']+' to '+report['end']])
    row(['Status: '+('WITHHELD' if report['blocked'] else 'PROVISIONAL' if not report['complete'] else 'POSTED HISTORY')])
    row(['Amounts in USD. Values beyond Excel numeric precision are stored as exact text.'])
    for warning in report['warnings']:row([warning])
    row(['Account / description']+report['columns'],2)
    header=len(rows)
    for item in report['rows']:
        s=2 if item['style']=='heading' else 3 if item['style'] in ('total','subtotal','check') else 0
        row([item['label']]+item['values'],s,numeric=True,percent_last=bool(report['comparison_end']))
    xml=f'<?xml version="1.0" encoding="UTF-8" standalone="yes"?><worksheet xmlns="{NS}"><sheetViews><sheetView workbookViewId="0"><pane ySplit="{header}" topLeftCell="A{header+1}" activePane="bottomLeft" state="frozen"/></sheetView></sheetViews><cols><col min="1" max="1" width="55" customWidth="1"/><col min="2" max="{max(2,len(report["columns"])+1)}" width="23" customWidth="1"/></cols><sheetData>'+''.join(rows)+'</sheetData></worksheet>'
    styles=f'''<?xml version="1.0" encoding="UTF-8"?><styleSheet xmlns="{NS}">
    <numFmts count="1"><numFmt numFmtId="164" formatCode="&quot;$&quot;#,##0.00;[Red](&quot;$&quot;#,##0.00);&quot;$&quot;0.00"/></numFmts>
    <fonts count="3"><font><sz val="11"/><name val="Calibri"/></font><font><b/><sz val="11"/><name val="Calibri"/></font><font><b/><color rgb="FFFFFFFF"/><sz val="11"/><name val="Calibri"/></font></fonts>
    <fills count="3"><fill><patternFill patternType="none"/></fill><fill><patternFill patternType="gray125"/></fill><fill><patternFill patternType="solid"><fgColor rgb="FF315779"/><bgColor indexed="64"/></patternFill></fill></fills>
    <borders count="1"><border><left/><right/><top/><bottom/><diagonal/></border></borders>
    <cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/></cellStyleXfs>
    <cellXfs count="7"><xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0"/><xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0"/><xf numFmtId="0" fontId="2" fillId="2" borderId="0" xfId="0" applyFont="1" applyFill="1"/><xf numFmtId="0" fontId="1" fillId="0" borderId="0" xfId="0" applyFont="1"/><xf numFmtId="164" fontId="0" fillId="0" borderId="0" xfId="0" applyNumberFormat="1"/><xf numFmtId="164" fontId="1" fillId="0" borderId="0" xfId="0" applyFont="1" applyNumberFormat="1"/><xf numFmtId="10" fontId="0" fillId="0" borderId="0" xfId="0" applyNumberFormat="1"/></cellXfs>
    <cellStyles count="1"><cellStyle name="Normal" xfId="0" builtinId="0"/></cellStyles></styleSheet>'''
    content=f'<Types xmlns="{CT}"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/><Override PartName="/xl/worksheets/sheet1.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/><Override PartName="/xl/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml"/></Types>'
    output=BytesIO()
    with ZipFile(output,'w',ZIP_DEFLATED) as z:
        z.writestr('[Content_Types].xml',content)
        z.writestr('_rels/.rels',f'<Relationships xmlns="{REL}"><Relationship Id="rId1" Type="{OFF}/officeDocument" Target="xl/workbook.xml"/></Relationships>')
        z.writestr('xl/workbook.xml',f'<workbook xmlns="{NS}" xmlns:r="{OFF}"><bookViews><workbookView/></bookViews><sheets><sheet name="Statement" sheetId="1" r:id="rId1"/></sheets></workbook>')
        z.writestr('xl/_rels/workbook.xml.rels',f'<Relationships xmlns="{REL}"><Relationship Id="rId1" Type="{OFF}/worksheet" Target="worksheets/sheet1.xml"/><Relationship Id="rId2" Type="{OFF}/styles" Target="styles.xml"/></Relationships>')
        z.writestr('xl/worksheets/sheet1.xml',xml)
        z.writestr('xl/styles.xml',styles)
    return output.getvalue()
