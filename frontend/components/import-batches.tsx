'use client';
import Link from 'next/link';
import Pagination from './pagination';
import {useEffect,useState,useRef} from 'react';
type Entity={entity_id:string;name:string};
type Issue={source_line?:number;transaction_id?:string;code:string};
type Line={source_line:number;raw:Record<string,string>;corporate_code?:string|null;intercompany:boolean;resolved_counterparty:string|null};
type History={action:string;actor:string;at:string;comment:string};
type Group={group_no:number;transaction_id:string;status:string;revision:number;reviewer:string|null;comment:string;issues:Issue[];requires_review:boolean;rows:Line[];history:History[]};
type Batch={batch_id:number;filename:string;entity:string;period:string;status:string;revision:number;uploader:string;line_count:number;total_debits:string;total_credits:string;requires_review:boolean;own:boolean;corporate:boolean;issue_count:number;group_counts:Record<string,number>;total_batches:number;groups?:Group[];history?:History[]};
type Action='request_post'|'approve'|'reject'|'post'|'dismiss';
const human=(s:string)=>s.replaceAll('_',' ');
const money=(s:string)=>{const m=/^(\d+)(?:\.(\d+))?$/.exec(s);return m?'$'+m[1].replace(/\B(?=(\d{3})+(?!\d))/g,',')+'.'+(m[2]??'').padEnd(2,'0').slice(0,2):'—';};
const attention=(b:Batch)=>['blocked','pending_review','approved','rejected'].some(s=>(b.group_counts[s]??0)>0);
export default function ImportBatches({entities,selectedEntity,refreshKey=0,reviewOnly=false,canEdit=true,actor,initialBatch,editOnly=false,saved=false}:{entities:Entity[];selectedEntity?:string;refreshKey?:number;reviewOnly?:boolean;canEdit?:boolean;actor:string;initialBatch?:number;editOnly?:boolean;saved?:boolean}){
 const [choice,setChoice]=useState(entities.length===1?entities[0].entity_id:'');
 const entity=selectedEntity??choice;
 const [batches,setBatches]=useState<Batch[]>([]);
 const [selected,setSelected]=useState<number|null>(initialBatch??null);
 const [detail,setDetail]=useState<Batch|null>(null);
 const [groupNo,setGroupNo]=useState<number|null>(null);
 const [version,setVersion]=useState(0);
 const [error,setError]=useState('');
 const [notice,setNotice]=useState('');
 const [comment,setComment]=useState('');
 const [busy,setBusy]=useState(false);
 const [page,setPage]=useState(0);
 const [lineSize,setLineSize]=useState(10);
 const [groupSize,setGroupSize]=useState(10);
 const [batchSize,setBatchSize]=useState(10);
 const [editing,setEditing]=useState(false);
 type CorrectionLine={account_code:string;debit_amount:string;credit_amount:string;transaction_date:string;notes:string;intercompany_flag:string;counterparty_id:string};
 const [correction,setCorrection]=useState<CorrectionLine[]>([]);
 const [batchPage,setBatchPage]=useState(0);
 const [groupPage,setGroupPage]=useState(0);
 const [reversalDate,setReversalDate]=useState('');
 const working=useRef(false);
 useEffect(()=>{
  let active=true;
  if(!entity||initialBatch!==undefined)return;
  fetch('/api/import-batches?'+new URLSearchParams({entity,offset:String(batchPage*batchSize),limit:String(batchSize),review:String(reviewOnly)}),{cache:'no-store'}).then(async res=>{const data=await res.json();if(!res.ok)throw Error(data.error||'Saved imports unavailable');return data.batches as Batch[];})
   .then(data=>{if(active)setBatches(data);}).catch(e=>{if(active)setError(String(e.message||e));});
  return()=>{active=false;};
 },[entity,refreshKey,version,batchPage,batchSize,initialBatch,reviewOnly]);
 useEffect(()=>{
  let active=true;
  if(!entity||selected===null)return;
  fetch('/api/import-batches?'+new URLSearchParams({entity,batch:String(selected)}),{cache:'no-store'})
   .then(async res=>{const data=await res.json();if(!res.ok)throw Error(data.error||'Import unavailable');return data.batches[0] as Batch|undefined;})
   .then(data=>{if(active)setDetail(data??null);}).catch(e=>{if(active)setError(String(e.message||e));});
  return()=>{active=false;};
 },[entity,selected,refreshKey,version]);
 const group=detail?.groups?.find(g=>g.group_no===groupNo);
 const beginCorrection=()=>{
  if(!group)return;
  setCorrection(group.rows.map(r=>({account_code:r.raw.account_code??'',debit_amount:r.raw.debit_amount??'',credit_amount:r.raw.credit_amount??'',transaction_date:r.raw.transaction_date??'',notes:r.raw.notes??'',intercompany_flag:r.raw.intercompany_flag??'0',counterparty_id:r.raw.counterparty_id??''})));
  setComment('');setEditing(true);
 };
 const saveCorrection=async()=>{
  if(!detail||!group||working.current||!comment.trim()||detail.entity!==entity||detail.batch_id!==selected)return;
  working.current=true;setBusy(true);setError('');
  try{
   const res=await fetch('/api/import-correction',{method:'POST',headers:{'Content-Type':'application/json'},cache:'no-store',body:JSON.stringify({entity,batch_id:detail.batch_id,group_no:group.group_no,revision:group.revision,comment,lines:correction})});
   const data=await res.json();if(!res.ok)throw Error(data.error||'Correction failed');
   setEditing(false);setComment('');setNotice('Journal transaction saved. Request posting when ready.');setVersion(v=>v+1);
   window.dispatchEvent(new Event('oneledger:review-changed'));
  }catch(e){setError(e instanceof Error?e.message:'Correction failed');}
  finally{working.current=false;setBusy(false);}
 };
 const act=async(action:Action,target?:Group)=>{
  if(!detail||!canEdit||working.current||detail.entity!==entity||editing)return;
  if(['approve','reject','dismiss'].includes(action)&&!comment.trim()){setError('Enter a comment.');return;}
  if(action==='dismiss'&&!window.confirm('Dismiss this unresolved source transaction? Its audit history is retained; no ledger entry is created.'))return;
  if(['request_post','post'].includes(action)&&!window.confirm(target?'Process this source transaction?':'Process every ready transaction? Ordinary transactions post; intercompany transactions wait for review; blocked groups stay unposted.'))return;
  working.current=true;setBusy(true);setError('');setNotice('');
  try{
   const res=await fetch('/api/import-batches',{method:'POST',headers:{'Content-Type':'application/json'},cache:'no-store',body:JSON.stringify({entity,batch_id:detail.batch_id,revision:target?.revision??detail.revision,group_no:target?.group_no??null,action,comment})});
   const data=await res.json();if(!res.ok)throw Error(data.error||'Action failed');
   setComment('');setNotice('Import #'+data.batch_id+' — '+human(data.status)+'. Inspect transaction status below.');setVersion(v=>v+1);
   window.dispatchEvent(new Event('oneledger:review-changed'));
  }catch(e){setError(e instanceof Error?e.message:'Refresh before retrying.');}
  finally{working.current=false;setBusy(false);}
 };
 const reverse=async()=>{
  if(!detail||!group||!reversalDate||working.current||!window.confirm('Create a linked reversal journal draft? The original stays posted.'))return;
  working.current=true;setBusy(true);setError('');
  try{const res=await fetch('/api/import-reversal',{method:'POST',headers:{'Content-Type':'application/json'},cache:'no-store',body:JSON.stringify({entity,batch_id:detail.batch_id,transaction_id:group.transaction_id,new_key:crypto.randomUUID(),reversal_date:reversalDate})});const data=await res.json();if(!res.ok)throw Error(data.error||'Reversal unavailable');setNotice('Reversal journal #'+data.batch_id+' created. Open Journal Entries and review the saved draft before posting.');}
  catch(e){setError(e instanceof Error?e.message:'Reversal failed');}finally{working.current=false;setBusy(false);}
 };
 const visible=reviewOnly?batches.filter(attention):batches;
 const independent=!!detail&&detail.corporate&&!detail.own&&canEdit;
 const groups=detail?.groups??[];
 return <section className="panel">
 <div className="table-header"><div><strong>{reviewOnly?'Imported Journal Exceptions & Review':'Saved Journal Batch'}</strong><p>Process each source transaction independently. Correct blocked exports and revalidate; posted source IDs remain protected.</p></div><button className="btn" disabled={busy||editing} onClick={()=>setVersion(v=>v+1)}>Refresh</button></div>
 {selectedEntity===undefined&&initialBatch===undefined&&<div className="accounting-controls"><label>Posting entity <select value={choice} disabled={busy||entities.length<=1} onChange={e=>{setChoice(e.target.value);setBatches([]);setDetail(null);setSelected(null);setGroupNo(null);setBatchPage(0);setComment('');setNotice('');}}><option value="">Select entity</option>{entities.map(e=><option key={e.entity_id} value={e.entity_id}>{e.entity_id} — {e.name}</option>)}</select></label></div>}
 {error&&<p className="warning" role="alert">{error}</p>}{notice&&<p role="status">{notice}</p>}
 {initialBatch===undefined&&<><div className="table-scroll"><table className="ledger-table"><thead><tr><th>Batch</th><th>Entity ID</th><th>Period</th><th>Created By</th><th>Status</th><th>Transactions</th><th>Issues</th><th>File Debits</th><th>File Credits</th></tr></thead><tbody>
 {visible.slice(0,batchSize).map(b=><tr key={b.batch_id}><td><button className="btn" disabled={busy} onClick={()=>{setEditing(false);setDetail(null);setSelected(b.batch_id);setGroupNo(null);setGroupPage(0);setComment('');setNotice('');}}>#{b.batch_id}</button></td><td>{b.entity}</td><td>{b.period}</td><td>{b.uploader}</td><td>{human(b.status)}</td><td>{Object.entries(b.group_counts).map(([s,n])=>n+' '+human(s)).join(' · ')}</td><td>{b.issue_count}</td><td>{money(b.total_debits)}</td><td>{money(b.total_credits)}</td></tr>)}
 </tbody></table></div>{!visible.length&&<p className="empty">{entity?'No matching imports on this page.':'Select an entity.'}</p>}
 <Pagination total={batches[0]?.total_batches??0} page={batchPage} size={batchSize} onPage={setBatchPage} onSize={n=>{setBatchSize(n);setBatchPage(0);}} disabled={busy}/></>}
 {detail&&detail.entity===entity&&detail.batch_id===selected&&<>{saved&&<p role="status">{detail.groups?.length??0} journal entries saved to Batch #{detail.batch_id} ({detail.line_count} lines). Review before requesting posting.</p>}<div className="table-header"><div><strong>Batch #{detail.batch_id} — {detail.entity}</strong><p>{human(detail.status)} · {detail.uploader}</p></div>{(detail.group_counts.posted??0)>0&&<Link className="btn" href={'/csv-import/source?'+new URLSearchParams({entity,batch:String(detail.batch_id)})}>Posted source</Link>}</div>
 {reviewOnly&&detail.own&&canEdit&&<Link className="btn" href={'/journal-entries/edit?'+new URLSearchParams({entity,batch:String(detail.batch_id),kind:'import'})}>Edit Journal Entry</Link>}
 {editOnly&&detail.own&&canEdit&&!editing&&(detail.group_counts.draft??0)>0&&<button className="btn primary" disabled={busy} onClick={()=>void act('request_post')}>Request Posting — Ready Transactions</button>}
 <div className="table-scroll"><table className="ledger-table"><thead><tr><th>Transaction</th><th>Lines</th><th>Status</th><th>Issues</th><th>Reviewer</th></tr></thead><tbody>{groups.slice(groupPage*groupSize,(groupPage+1)*groupSize).map(g=><tr key={g.group_no}><td><button className="btn" disabled={busy||editing} onClick={()=>{setEditing(false);setGroupNo(g.group_no);setPage(0);setComment('');setReversalDate('');}}>{g.transaction_id||'(missing ID)'}</button></td><td>{g.rows.length}</td><td>{human(g.status)}</td><td>{g.issues.length||g.comment||'—'}</td><td>{g.reviewer??'—'}</td></tr>)}</tbody></table></div>
 <Pagination total={groups.length} page={groupPage} size={groupSize} onPage={setGroupPage} onSize={n=>{setGroupSize(n);setGroupPage(0);}} disabled={busy||editing}/>
 {group&&<><h3>Transaction {group.transaction_id||'(missing ID)'} — {human(group.status)}</h3>{group.comment&&<p className="warning">{group.comment}</p>}
 {!!group.issues.length&&<div className="warning"><p>Resolve mapping exceptions in ERP Mapping, or correct the source file. Re-upload the same original file to refresh mapping validation. Dismiss obsolete unresolved groups after correction.</p><ul>{group.issues.slice(0,30).map((i,n)=><li key={n}>{i.source_line!==undefined?'Line '+i.source_line+': ':''}{human(i.code)}</li>)}</ul></div>}
 <div className="table-scroll"><table className="ledger-table"><thead><tr><th>CSV line</th><th>ERP account</th>{detail.corporate&&<th>Corporate account</th>}<th>Debit</th><th>Credit</th><th>Date</th><th>Partner</th><th>Notes</th><th>Issues</th></tr></thead><tbody>{group.rows.slice(page*lineSize,(page+1)*lineSize).map(r=><tr key={r.source_line}><td>{r.source_line}</td><td>{r.raw.account_code}</td>{detail.corporate&&<td>{r.corporate_code??'—'}</td>}<td>{r.raw.debit_amount||'—'}</td><td>{r.raw.credit_amount||'—'}</td><td>{r.raw.transaction_date}</td><td>{r.resolved_counterparty??(r.intercompany?'Unresolved':'—')}</td><td>{r.raw.notes||'—'}</td><td>{group.issues.filter(i=>i.source_line===r.source_line||i.transaction_id===group.transaction_id).map(i=>human(i.code)).join('; ')||'—'}</td></tr>)}</tbody></table></div>
 <Pagination total={group.rows.length} page={page} size={lineSize} onPage={setPage} onSize={n=>{setLineSize(n);setPage(0);}} disabled={busy||editing}/>
 {editOnly&&group.status==='draft'&&detail.own&&canEdit&&!editing&&<button className="btn primary" disabled={busy} onClick={()=>void act('request_post',group)}>Request Posting</button>}
 {!editing&&((reviewOnly&&['pending_review','approved'].includes(group.status)&&independent)||(editOnly&&['draft','blocked','rejected'].includes(group.status)&&detail.own&&canEdit))&&<div className="accounting-controls"><label>Comment <input value={comment} maxLength={2000} disabled={busy} onChange={e=>setComment(e.target.value)}/></label>
 {reviewOnly&&group.status==='pending_review'&&independent&&<button className="btn primary" disabled={busy||!comment.trim()} onClick={()=>void act('approve',group)}>Approve</button>}
 {reviewOnly&&['pending_review','approved'].includes(group.status)&&independent&&<button className="btn" disabled={busy||!comment.trim()} onClick={()=>void act('reject',group)}>Return for Correction</button>}
 {editOnly&&['draft','blocked','rejected'].includes(group.status)&&detail.own&&canEdit&&<button className="btn" disabled={busy||!comment.trim()} onClick={()=>void act('dismiss',group)}>Dismiss Unresolved Transaction</button>}</div>}
 {reviewOnly&&group.status==='approved'&&independent&&group.reviewer===actor&&<button className="btn primary" disabled={busy} onClick={()=>void act('post',group)}>Finalize Posting</button>}
 {!reviewOnly&&group.status==='posted'&&detail.corporate&&canEdit&&<div className="accounting-controls"><label>Reversal date <input type="date" value={reversalDate} disabled={busy} onChange={e=>setReversalDate(e.target.value)}/></label><button className="btn" disabled={busy||!reversalDate} onClick={()=>void reverse()}>Create Reversal Draft</button><Link className="btn" href="/journal-entries/edit">Edit Journal Entry</Link></div>}
 {editOnly&&detail.own&&canEdit&&['draft','blocked','rejected'].includes(group.status)&&!editing&&<button className="btn" disabled={busy} onClick={beginCorrection}>Edit Transaction</button>}
 {editing&&<div className="panel"><h3>Edit unposted transaction</h3><p>Source ID and row count are fixed. Original CSV and prior versions are retained.</p>
 <div className="table-scroll"><table className="ledger-table"><thead><tr>{['Account','Debit','Credit','Date','Notes','IC (0/1)','Partner'].map(x=><th key={x}>{x}</th>)}</tr></thead><tbody>{correction.slice(page*lineSize,(page+1)*lineSize).map((line,i)=><tr key={i+page*lineSize}>{(Object.keys(line) as (keyof CorrectionLine)[]).map(field=><td key={field}><input aria-label={field+' line '+(i+page*lineSize+1)} value={line[field]} disabled={busy} onChange={e=>{const index=i+page*lineSize;setCorrection(old=>old.map((row,n)=>n===index?{...row,[field]:e.target.value}:row));}}/></td>)}</tr>)}</tbody></table></div>
 <Pagination total={correction.length} page={page} size={lineSize} onPage={setPage} onSize={n=>{setLineSize(n);setPage(0);}} disabled={busy}/>
 <label>Correction reason <input value={comment} maxLength={2000} onChange={e=>setComment(e.target.value)} disabled={busy}/></label><div className="journal-actions"><button className="btn" disabled={busy} onClick={()=>{setEditing(false);setComment('');}}>Cancel</button><button className="btn primary" disabled={busy||!comment.trim()} onClick={()=>void saveCorrection()}>Save Changes</button></div></div>}
 <h3>Transaction history</h3><div className="table-scroll"><table className="ledger-table"><thead><tr><th>Action</th><th>Actor</th><th>Time</th><th>Comment</th></tr></thead><tbody>{group.history.map((h,i)=><tr key={i}><td>{human(h.action)}</td><td>{h.actor}</td><td>{h.at}</td><td>{h.comment}</td></tr>)}</tbody></table></div></>}
 </>}
 </section>;
}
