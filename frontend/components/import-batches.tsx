'use client';
import {useEffect,useState,useRef} from 'react';
type Entity={entity_id:string;name:string};
type Issue={source_line?:number;transaction_id?:string;code:string};
type Line={source_line:number;raw:Record<string,string>;corporate_code?:string|null;intercompany:boolean;resolved_counterparty:string|null};
type Batch={batch_id:number;filename:string;entity:string;period:string;status:string;revision:number;uploader:string;reviewer:string|null;comment:string;line_count:number;total_debits:string;total_credits:string;requires_review:boolean;own:boolean;corporate:boolean;issue_count:number;issues?:Issue[];rows?:Line[];history?:{action:string;actor:string;at:string;comment:string}[]};
type Action='request_post'|'approve'|'reject'|'post';
const human=(s:string)=>s.replaceAll('_',' ');
const money=(s:string)=>{const m=/^(\d+)(?:\.(\d+))?$/.exec(s);return m?'$'+m[1].replace(/\B(?=(\d{3})+(?!\d))/g,',')+'.'+(m[2]??'').padEnd(2,'0').slice(0,2):'—';};
export default function ImportBatches({entities,selectedEntity,refreshKey=0,reviewOnly=false,canEdit=true,actor}:{entities:Entity[];selectedEntity?:string;refreshKey?:number;reviewOnly?:boolean;canEdit?:boolean;actor:string}){
 const [choice,setChoice]=useState(entities.length===1?entities[0].entity_id:'');
 const entity=selectedEntity??choice;
 const [batches,setBatches]=useState<Batch[]>([]);
 const [selected,setSelected]=useState<number|null>(null);
 const [detail,setDetail]=useState<Batch|null>(null);
 const [version,setVersion]=useState(0);
 const [error,setError]=useState('');
 const [notice,setNotice]=useState('');
 const [comment,setComment]=useState('');
 const [busy,setBusy]=useState(false);
 const [page,setPage]=useState(0);
 const working=useRef(false);
 useEffect(()=>{
  let active=true;setBatches([]);setError('');
  if(!entity)return;
  fetch('/api/import-batches?'+new URLSearchParams({entity}),{cache:'no-store'}).then(async res=>{const data=await res.json();if(!res.ok)throw Error(data.error||'Saved imports unavailable');return data.batches as Batch[];})
   .then(data=>{if(active)setBatches(data);}).catch(e=>{if(active)setError(String(e.message||e));});
  return()=>{active=false;};
 },[entity,refreshKey,version]);
 useEffect(()=>{
  let active=true;setDetail(null);setPage(0);
  if(!entity||selected===null)return;
  fetch('/api/import-batches?'+new URLSearchParams({entity,batch:String(selected)}),{cache:'no-store'})
   .then(async res=>{const data=await res.json();if(!res.ok)throw Error(data.error||'Import unavailable');return data.batches[0] as Batch|undefined;})
   .then(data=>{if(active)setDetail(data??null);}).catch(e=>{if(active)setError(String(e.message||e));});
  return()=>{active=false;};
 },[entity,selected,refreshKey,version]);
 const act=async(action:Action)=>{
  if(!detail||!canEdit||working.current||detail.entity!==entity)return;
  if(['approve','reject'].includes(action)&&!comment.trim()){setError('Enter a review comment.');return;}
  if(['request_post','post'].includes(action)&&!window.confirm('Request posting of this entire CSV batch? Ordinary imports post immediately; intercompany imports require independent review.'))return;
  working.current=true;setBusy(true);setError('');setNotice('');
  try{
   const res=await fetch('/api/import-batches',{method:'POST',headers:{'Content-Type':'application/json'},cache:'no-store',body:JSON.stringify({entity,batch_id:detail.batch_id,revision:detail.revision,action,comment})});
   const data=await res.json();if(!res.ok)throw Error(data.error||'Action failed');
   setComment('');setNotice('Import #'+data.batch_id+' — '+human(data.status));setVersion(v=>v+1);
   window.dispatchEvent(new Event('oneledger:review-changed'));
  }catch(e){setError(e instanceof Error?e.message:'Refresh before retrying.');}
  finally{working.current=false;setBusy(false);}
 };
 const visible=reviewOnly?batches.filter(b=>['blocked','pending_review','approved','rejected'].includes(b.status)):batches;
 const independent=!!detail&&detail.corporate&&!detail.own&&canEdit;
 return <section className="panel">
 <div className="table-header"><div><strong>{reviewOnly?'CSV Import Exceptions & Review':'Saved CSV Imports'}</strong><p>{reviewOnly?'Blocked imports require mapping approval or source correction. Valid intercompany files require independent approval.':'Saved imports survive reload. Re-upload the same file to revalidate; corrected exports are separate batches.'}</p></div><button className="btn" disabled={busy} onClick={()=>setVersion(v=>v+1)}>Refresh</button></div>
 {selectedEntity===undefined&&<div className="accounting-controls"><label>Posting subsidiary <select value={choice} disabled={busy||entities.length<=1} onChange={e=>{setChoice(e.target.value);setSelected(null);setComment('');setNotice('');}}><option value="">Select subsidiary</option>{entities.map(e=><option key={e.entity_id} value={e.entity_id}>{e.entity_id} — {e.name}</option>)}</select></label></div>}
 {error&&<p className="warning" role="alert">{error}</p>}{notice&&<p role="status">{notice}</p>}
 <div className="table-scroll"><table className="ledger-table"><thead><tr><th>Batch</th><th>File</th><th>Period</th><th>Uploader</th><th>Status</th><th>Lines</th><th>Issues</th><th>Debits</th><th>Credits</th></tr></thead><tbody>
 {visible.map(b=><tr key={b.batch_id}><td><button className="btn" disabled={busy} onClick={()=>{setSelected(b.batch_id);setComment('');setNotice('');}}>#{b.batch_id}</button></td><td>{b.filename}</td><td>{b.period}</td><td>{b.uploader}</td><td>{human(b.status)}</td><td>{b.line_count}</td><td>{b.issue_count}</td><td>{money(b.total_debits)}</td><td>{money(b.total_credits)}</td></tr>)}
 </tbody></table></div>{!visible.length&&<p className="empty">{entity?'No matching saved imports.':'Select a subsidiary.'}</p>}
 <p className="muted">Shows up to 100 recent or actionable imports per subsidiary.</p>
 {detail&&detail.entity===entity&&<><div className="table-header"><div><strong>Import #{detail.batch_id} — {detail.filename}</strong><p>{human(detail.status)} · revision {detail.revision} · {detail.uploader}</p></div></div>
 {detail.comment&&<p className="warning">{detail.comment}</p>}
 {!!detail.issues?.length&&<div className="warning"><strong>{detail.issues.length} unresolved issues</strong><p>Approve missing account mappings in ERP Mapping, or correct the source file. Re-upload the same original file to refresh mapping validation.</p><ul>{detail.issues.slice(0,30).map((i,n)=><li key={n}>{i.source_line!==undefined?'Line '+i.source_line+': ':i.transaction_id?'Transaction '+i.transaction_id+': ':''}{human(i.code)}</li>)}</ul></div>}
 <div className="table-scroll"><table className="ledger-table"><thead><tr><th>CSV line</th><th>Transaction</th><th>ERP account</th>{detail.corporate&&<th>Corporate account</th>}<th>Debit</th><th>Credit</th><th>Date</th><th>Partner</th><th>Notes</th><th>Issues</th></tr></thead><tbody>
 {(detail.rows??[]).slice(page*100,(page+1)*100).map(r=><tr key={r.source_line}><td>{r.source_line}</td><td>{r.raw.transaction_id}</td><td>{r.raw.account_code}</td>{detail.corporate&&<td>{r.corporate_code??'—'}</td>}<td>{r.raw.debit_amount||'—'}</td><td>{r.raw.credit_amount||'—'}</td><td>{r.raw.transaction_date}</td><td>{r.resolved_counterparty??(r.intercompany?'Unresolved':'—')}</td><td>{r.raw.notes||'—'}</td><td>{(detail.issues??[]).filter(i=>i.source_line===r.source_line||i.transaction_id===r.raw.transaction_id).map(i=>human(i.code)).join('; ')||'—'}</td></tr>)}
 </tbody></table></div>
 <div className="journal-actions"><span>{detail.line_count?page*100+1:0}–{Math.min((page+1)*100,detail.line_count)} of {detail.line_count}</span><button className="btn" disabled={page===0} onClick={()=>setPage(p=>p-1)}>Previous</button><button className="btn" disabled={(page+1)*100>=detail.line_count} onClick={()=>setPage(p=>p+1)}>Next</button></div>
 {detail.status==='draft'&&detail.own&&canEdit&&<button className="btn primary" disabled={busy} onClick={()=>void act('request_post')}>Request Posting</button>}
 {detail.status==='pending_review'&&independent&&<div className="accounting-controls"><label>Review comment <input value={comment} maxLength={2000} disabled={busy} onChange={e=>setComment(e.target.value)}/></label><button className="btn primary" disabled={busy||!comment.trim()} onClick={()=>void act('approve')}>Approve</button><button className="btn" disabled={busy||!comment.trim()} onClick={()=>void act('reject')}>Return for Correction</button></div>}
 {detail.status==='approved'&&independent&&detail.reviewer===actor&&<button className="btn primary" disabled={busy} onClick={()=>void act('post')}>Finalize Posting</button>}
 <h3>Import history</h3><div className="table-scroll"><table className="ledger-table"><thead><tr><th>Action</th><th>Actor</th><th>Time</th><th>Comment</th></tr></thead><tbody>{detail.history?.map((h,i)=><tr key={i}><td>{human(h.action)}</td><td>{h.actor}</td><td>{h.at}</td><td>{h.comment}</td></tr>)}</tbody></table></div>
 </>}
 </section>;
}
