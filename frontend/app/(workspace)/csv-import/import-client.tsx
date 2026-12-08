'use client';
import {useState} from 'react';
import ImportBatches from '../../../components/import-batches';
type Entity={entity_id:string;name:string};
type Row={source_line:number;raw:Record<string,string>;corporate_code?:string|null;mapping_revision?:number|null;mapped:boolean;debit_minor:number|null;credit_minor:number|null;intercompany:boolean;resolved_counterparty:string|null};
type Issue={source_line?:number;transaction_id?:string;code:string};
type Preview={entity:string;posting_month:string;erp_tier:number;mode:'corporate'|'local';rows:Row[];issues:Issue[];total_debit_minor:number;total_credit_minor:number;transaction_count:number;review_transaction_count:number;requires_review:boolean;validation_passed:boolean};
const money=(n:number|null)=>n===null?'—':(n/100).toLocaleString('en-US',{style:'currency',currency:'USD'});
const human=(s:string)=>s.replaceAll('_',' ');
const PAGE=100;
export default function ImportClient({entities,actor}:{entities:Entity[];actor:string}){
 const [entity,setEntity]=useState(entities.length===1?entities[0].entity_id:'');
 const [period,setPeriod]=useState(new Date().toLocaleDateString('en-CA').slice(0,7));
 const [file,setFile]=useState<File|null>(null);
 const [result,setResult]=useState<Preview|null>(null);
 const [busy,setBusy]=useState(false);
 const [error,setError]=useState('');
 const [page,setPage]=useState(0);
 const [refreshKey,setRefreshKey]=useState(0);
 const [notice,setNotice]=useState('');
 const reset=()=>{setResult(null);setError('');setPage(0);setNotice('');};
 const preview=async()=>{
  if(busy||!entity||!period||!file)return;
  reset();
  if(!file.name.toLowerCase().endsWith('.csv')||file.size===0||file.size>2_000_000){setError('Select a nonempty .csv file up to 2 MB.');return;}
  setBusy(true);
  try{
   const res=await fetch('/api/import-preview?'+new URLSearchParams({entity,period}),{method:'POST',headers:{'Content-Type':'text/csv'},body:file,cache:'no-store'});
   const data=await res.json();if(!res.ok)throw Error(data.error||'Preview failed');
   setResult(data as Preview);
  }catch(e){setError(e instanceof Error?e.message:'Preview failed');}finally{setBusy(false);}
 };
 const saveBatch=async()=>{
  if(busy||!entity||!period||!file||!result)return;
  setBusy(true);setError('');setNotice('');
  try{const res=await fetch('/api/import-preview?'+new URLSearchParams({entity,period,filename:file.name}),{method:'POST',headers:{'Content-Type':'text/csv'},body:file,cache:'no-store'});const data=await res.json();if(!res.ok)throw Error(data.error||'Unable to save import');setNotice('Import #'+data.batch_id+' — '+human(data.status)+'. Open the saved batch below.');setRefreshKey(k=>k+1);window.dispatchEvent(new Event('oneledger:review-changed'));}catch(e){setError(e instanceof Error?e.message:'Save failed; refresh before retrying.');}finally{setBusy(false);}
 };
 return <>
  <div className="panel"><div className="table-header"><div><strong>Upload a OneLedger CSV</strong><p>One entity and one posting month per file. HQ uses corporate account codes; subsidiaries use their own ERP codes. Maximum 2 MB and 5,000 lines.</p></div></div>
  <div className="journal-actions"><a className="btn" download href="/templates/oneledger-import-template.csv">Download Template</a><a className="btn" download href="/templates/oneledger-import-example.csv">Download Example</a></div>
  <div className="accounting-controls"><label>Posting entity <select value={entity} disabled={busy||entities.length<=1} onChange={e=>{setEntity(e.target.value);reset();}}><option value="">Select subsidiary</option>{entities.map(e=><option key={e.entity_id} value={e.entity_id}>{e.entity_id} — {e.name}</option>)}</select></label>
  <label>Posting month <input type="month" value={period} disabled={busy} onChange={e=>{setPeriod(e.target.value);reset();}}/></label>
  <label>CSV file <input type="file" accept=".csv,text/csv" disabled={busy} onChange={e=>{setFile(e.target.files?.[0]??null);reset();}}/></label>
  <button type="button" className="btn primary" disabled={busy||!entity||!period||!file} onClick={()=>{void preview();}}>{busy?'Validating…':'Validate CSV'}</button></div>
  <p className="muted">Validation is preview-only. Save the import to retain source data and validation results; posting is a separate action.</p>
  {error&&<p className="warning" role="alert">{error}</p>}{notice&&<p role="status">{notice}</p>}</div>
  {result&&<><div className="panel"><div className="table-header"><div><strong>{result.validation_passed?(result.requires_review?'Valid — independent review required':'Validation passed'):'Validation issues found'}</strong><p>{result.entity} · {result.erp_tier===0?'Corporate HQ': 'Tier '+result.erp_tier} · {result.posting_month}</p></div><span className="pill">PREVIEW</span></div>
   <div className="journal-actions"><span>Transactions: <strong>{result.transaction_count}</strong></span><span>Lines: <strong>{result.rows.length}</strong></span><span>Debits: <strong>{money(result.total_debit_minor)}</strong></span><span>Credits: <strong>{money(result.total_credit_minor)}</strong></span><span>Intercompany transactions: <strong>{result.review_transaction_count}</strong></span><span>Issues: <strong>{result.issues.length}</strong></span></div>
   {!!result.issues.length&&<p className="warning">Resolve issues before posting the affected transaction. Other valid transactions can proceed. Unmapped codes need an approved ERP mapping; invalid or missing source information needs correction or review. Totals include only valid amounts.</p>}
   <div className="table-scroll"><table className="ledger-table"><thead><tr><th>CSV line</th><th>Transaction ID</th><th>ERP account</th>{result.mode==='corporate'&&<th>Corporate account</th>}<th>Debit</th><th>Credit</th><th>Date</th><th>Partner</th><th>Status</th></tr></thead>
   <tbody>{result.rows.slice(page*PAGE,(page+1)*PAGE).map(r=>{const issues=result.issues.filter(i=>i.source_line===r.source_line||i.transaction_id===r.raw.transaction_id);return <tr key={r.source_line}><td>{r.source_line}</td><td className="code">{r.raw.transaction_id}</td><td className="code">{r.raw.account_code}</td>{result.mode==='corporate'&&<td>{r.corporate_code??'—'}</td>}<td>{money(r.debit_minor)}</td><td>{money(r.credit_minor)}</td><td>{r.raw.transaction_date}</td><td>{r.resolved_counterparty??(r.intercompany?'Unresolved':'—')}</td><td>{issues.length?issues.map(i=>human(i.code)).join('; '):r.intercompany?'Review required':r.mapped?'Mapped':'Unmapped'}</td></tr>;})}</tbody></table></div>
   {result.issues.filter(i=>i.source_line===undefined&&i.transaction_id===undefined).map((i,n)=><p className="warning" key={n}>{human(i.code)}</p>)}
   <div className="journal-actions"><span>{page*PAGE+1}–{Math.min((page+1)*PAGE,result.rows.length)} of {result.rows.length}</span><button className="btn" disabled={page===0} onClick={()=>setPage(p=>p-1)}>Previous</button><button className="btn" disabled={(page+1)*PAGE>=result.rows.length} onClick={()=>setPage(p=>p+1)}>Next</button></div>
   <div className="journal-actions"><button className="btn primary" disabled={busy||!file} onClick={()=>void saveBatch()}>{busy?'Working…':'Save Import Batch'}</button></div>
  </div></>}
  <ImportBatches key={entity} entities={entities} selectedEntity={entity} refreshKey={refreshKey} actor={actor}/>
 </>;
}
