'use client';
import {useRef,useState} from 'react';
import Link from 'next/link';
import {Download} from 'lucide-react';

type Kind='income'|'balance'|'trailing'|'cashflow'|'equity';
type Mode='monthly'|'quarterly'|'ytd'|'annual'|'asof'|'trailing';
type Drill={section:string;account:string;start:string;end:string;side:string};
type Statement={basis?:'combined'|'adjusted';entity:string;entity_name:string|null;mode:'local'|'corporate';kind:Kind;period_mode:Mode;title:string;start:string;end:string;comparison_end:string|null;columns:string[];rows:{label:string;values:(string|null)[];style:string;drills:(Drill|null)[]}[];warnings:string[];complete:boolean;blocked:boolean};
const kinds:{value:Kind;label:string}[]=[{value:'income',label:'Income Statement'},{value:'balance',label:'Balance Sheet'},{value:'trailing',label:'Trailing 12 Months'},{value:'cashflow',label:'Statement of Cash Flows'},{value:'equity',label:'Statement of Changes in Equity'}];
const modes:Record<Kind,Mode[]>={income:['monthly','quarterly','ytd','annual'],balance:['asof'],trailing:['trailing'],cashflow:['monthly','quarterly','ytd','annual'],equity:['quarterly','ytd','annual']};
const modeLabel:Record<Mode,string>={monthly:'Monthly',quarterly:'Quarterly',ytd:'Year to date',annual:'Annual',asof:'As of month end',trailing:'Trailing 12 months'};
const validEntity=/^(?:992580|509000|5090(?:0[1-9]|[1-4][0-9]|50))$/;
const money=(value:string|null)=>{if(value===null)return '—';const m=/^(-?)(\d+)\.(\d{2})$/.exec(value);return m?(m[1]?'(':'')+'$'+m[2].replace(/\B(?=(\d{3})+(?!\d))/g,',')+'.'+m[3]+(m[1]?')':''):'—';};
const today=()=>new Date().toLocaleDateString('en-CA').slice(0,7);
const alignEnd=(v:string,mode:Mode)=>{if(!/^\d{4}-\d{2}$/.test(v))return v;const m=Number(v.slice(5));return mode==='annual'?v.slice(0,4)+'-12':mode==='quarterly'?v.slice(0,4)+'-'+String(Math.ceil(m/3)*3).padStart(2,'0'):v;};
const drillUrl=(entity:string,d:Drill,basis?:string)=>'/financial-manager/general-ledger/statement-detail?'+new URLSearchParams({entity,...d,...(basis==='adjusted'?{basis}:{})}).toString();
export default function StatementClient(){
 const [entity,setEntity]=useState('');
 const [basis,setBasis]=useState<'combined'|'adjusted'>('combined');
 const [kind,setKind]=useState<Kind>('income');
 const [mode,setMode]=useState<Mode>('monthly');
 const [end,setEnd]=useState(today);
 const [compareOn,setCompareOn]=useState(false);
 const [compare,setCompare]=useState('');
 const [report,setReport]=useState<Statement|null>(null);
 const [query,setQuery]=useState('');
 const [busy,setBusy]=useState(false);
 const [error,setError]=useState('');
 const working=useRef(false);
 const canCompare=kind==='income'||kind==='balance';
 const chooseKind=(next:Kind)=>{const m=modes[next][0];setKind(next);setMode(m);setEnd(v=>alignEnd(v,m));setCompare('');setCompareOn(false);};
 const chooseMode=(m:Mode)=>{setMode(m);setEnd(v=>alignEnd(v,m));setCompare(v=>alignEnd(v,m));};
 const submit=async(e:React.FormEvent)=>{
  e.preventDefault();if(working.current)return;
  setError('');setReport(null);setQuery('');
  if(!validEntity.test(entity)){setError('Enter a valid six-digit entity ID.');return;}
  if(!end||end.startsWith('0000')||(compareOn&&canCompare&&!compare)){setError('Select a valid reporting month and comparison period if enabled.');return;}
  working.current=true;setBusy(true);
  try{
   const q=new URLSearchParams({entity,kind,mode,end,...(entity==='509000'&&basis==='adjusted'?{basis}:{}),...(compareOn&&canCompare?{compare}:{})}).toString();
   const res=await fetch('/api/financial-statements?'+q,{cache:'no-store'});
   const data=await res.json();if(!res.ok)throw Error(data.error||'Report unavailable');
   setReport(data as Statement);setQuery(q);
  }catch(e){setError(e instanceof Error?e.message:'Report unavailable');}finally{working.current=false;setBusy(false);}
 };
 const periodLabel=mode==='asof'?'Balance sheet month end':mode==='quarterly'?'Quarter ending month':mode==='annual'?'Fiscal year ending December':mode==='trailing'?'Trailing period ending month':'Period ending month';
 return <>
 <div className="heading-line"><div><div className="eyebrow">FINANCIAL MANAGER / FINANCIAL STATEMENTS</div><h1>Financial Statements</h1><p className="muted">Entity-specific and authorized combined statements from posted ledger activity.</p></div></div>
 <section className="panel"><form onSubmit={submit}><div className="accounting-controls">
 <label>Entity ID <input aria-label="Entity ID" inputMode="numeric" pattern="[0-9]{6}" maxLength={6} placeholder="Enter six-digit ID" value={entity} onChange={e=>setEntity(e.target.value)} disabled={busy} required/></label>
 {entity==='509000'&&<label>Reporting basis <select value={basis} disabled={busy} onChange={e=>setBasis(e.target.value as 'combined'|'adjusted')}><option value="combined">Before eliminations</option><option value="adjusted">After approved adjustments</option></select></label>}
 <label>Statement type <select value={kind} disabled={busy} onChange={e=>chooseKind(e.target.value as Kind)}>{kinds.map(k=><option key={k.value} value={k.value}>{k.label}</option>)}</select></label>
 {modes[kind].length>1&&<label>Period type <select value={mode} disabled={busy} onChange={e=>chooseMode(e.target.value as Mode)}>{modes[kind].map(m=><option key={m} value={m}>{modeLabel[m]}</option>)}</select></label>}
 <label>{periodLabel} <input type="month" value={end} onChange={e=>setEnd(e.target.value)} disabled={busy} required/></label>
 {canCompare&&<label><input type="checkbox" checked={compareOn} disabled={busy} onChange={e=>setCompareOn(e.target.checked)}/> Compare another period</label>}
 {canCompare&&compareOn&&<label>Comparison ending month <input type="month" value={compare} onChange={e=>setCompare(e.target.value)} disabled={busy} required/></label>}
 <button type="submit" className="btn primary" disabled={busy}>{busy?'Generating…':'Submit'}</button></div>
 <p className="muted">Enter an authorized operating subsidiary, Corporate HQ, or 509000 for corporate-only group reporting before or after approved adjustments. Reports use calendar months and USD.</p>
 </form>{error&&<p className="warning" role="alert">{error}</p>}</section>
 {report&&<section className="panel"><div className="table-header"><div><h2>{report.title}</h2><p>{report.entity} — {report.entity_name??'Entity'} · {report.kind==='balance'?'As of '+report.end:report.start+' to '+report.end}</p></div>
 {!report.blocked&&<a className="btn" href={'/api/financial-statements?'+query+'&export=xlsx'} download><Download size={16}/> Download Excel</a>}</div>
 <p className="muted">{report.blocked?'WITHHELD':report.complete?'POSTED HISTORY':'PROVISIONAL — REVIEW LIMITATIONS'} · USD</p>
 {report.warnings.map((w,i)=><p className="warning" key={i}>{w}</p>)}
 {!report.blocked&&<><div className="table-scroll"><table className="ledger-table"><thead><tr><th>Account / description</th>{report.columns.map((c,i)=><th className="numeric" key={i}>{c}</th>)}</tr></thead><tbody>
 {report.rows.map((row,i)=><tr key={i} style={row.style==='heading'?{background:'#f1f5f9',fontWeight:700}:row.style==='total'?{borderTop:'2px solid #315779',fontWeight:700}:row.style==='subtotal'||row.style==='check'?{fontWeight:600}:undefined}>
 <td>{row.label}</td>{row.values.map((v,j)=>{const d=row.drills[j],percent=report.comparison_end!==null&&j===row.values.length-1;const display=row.style==='heading'?'':percent?(v===null?'N/A':v+'%'):money(v);return <td key={j} className="numeric">{d?<Link className="amount-link" href={drillUrl(report.entity,d,report.basis)}>{display}</Link>:display}</td>;})}</tr>)}
 </tbody></table></div><p className="muted">Select an account amount to open its supporting posted General Ledger records for the exact statement period. Excel regenerates the report using the latest posted data for the displayed filters.</p></>}
 </section>}
 </>;
}
