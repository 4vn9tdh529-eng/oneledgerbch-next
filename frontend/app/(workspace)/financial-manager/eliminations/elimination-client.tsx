'use client';
import {useRef,useState} from 'react';
import {useRouter} from 'next/navigation';
import Link from 'next/link';
import type {CorporateAccount} from '../../../../lib/accounting';

type Kind='match'|'manual'|'reversal';
type Category='investment_equity'|'internal_income_expense'|'unrealized_profit'|'other';
type Line={account:string;debit:string;credit:string};
type SavedLine={code:string;name:string;section:string;debit:string;credit:string};
type Source={record_id:number;entity:string;transaction_id:string;account:string;period:string;partner:string|null;debit:string;credit:string;batch_origin:string|null;batch_number:number|null};
type Entry={id:string;period:string;kind:Kind;status:'pending'|'approved'|'rejected';reference:string;rationale:string;maker:string;submitted_at:string;reviewer:string|null;decided_at:string|null;decision_note:string|null;original_id:string|null;source_ids:number[];lines:SavedLine[];sources:Source[];request:{payload:{category?:Category}}};
type Suggestion={receivable_id:number;payable_id:number;creditor:string;debtor:string;reference:string;movement:string};
export type Workspace={period:string;locked:boolean;total:number;pending:number;entries:Entry[];suggestions:Suggestion[];suggestions_truncated:boolean};
const categories:{value:Category;label:string}[]=[{value:'investment_equity',label:'Investment / equity'},{value:'internal_income_expense',label:'Internal income / expense'},{value:'unrealized_profit',label:'Unrealized profit'},{value:'other',label:'Other noncash consolidation adjustment'}];
const blank=():Line=>({account:'',debit:'',credit:''});
const money=(v:string)=>{const m=/^(-?)(\d+)(?:\.(\d+))?$/.exec(v);return m?(m[1]?'-':'')+'$'+m[2].replace(/\B(?=(\d{3})+(?!\d))/g,',')+'.'+(m[3]??'').padEnd(2,'0').slice(0,2):'—';};
const validId=(v:string)=>/^[1-9][0-9]{0,9}$/.test(v)&&Number(v)<=2147483647;
const validMoney=(v:string)=>/^(0|[1-9][0-9]{0,11})(\.[0-9]{1,2})?$/.test(v||'0');
const minor=(v:string)=>{const [a,b='']=(v||'0').split('.');return BigInt(a)*BigInt(100)+BigInt(b.padEnd(2,'0'));};
async function mutate(payload:unknown,decision=false){
 const res=await fetch('/api/eliminations'+(decision?'?action=decision':''),{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify(payload),cache:'no-store'});
 const data=await res.json();if(!res.ok)throw Error(typeof data.error==='string'?data.error:'Adjustment request failed');
 return data;
}
export default function EliminationClient({report,username,canWrite,accounts}:{report:Workspace;username:string;canWrite:boolean;accounts:CorporateAccount[]}){
 const router=useRouter(),busyRef=useRef(false);
 const [busy,setBusy]=useState(false),[message,setMessage]=useState('');
 const [kind,setKind]=useState<Kind>('match'),[category,setCategory]=useState<Category>('internal_income_expense');
 const [rid,setRid]=useState(''),[pid,setPid]=useState(''),[original,setOriginal]=useState(''),[sources,setSources]=useState('');
 const [reference,setReference]=useState(''),[rationale,setRationale]=useState(''),[lines,setLines]=useState<Line[]>([blank(),blank()]);
 const [reviewNotes,setReviewNotes]=useState<Record<string,string>>({});
 const [decided,setDecided]=useState<Record<string,Entry['status']>>({});
 const pending=useRef<{fingerprint:string;id:string}|null>(null);
 const available=accounts.filter(a=>a.active&&!['10100','10600','20600'].includes(a.account_code));
 const edit=canWrite&&!report.locked&&!busy;
 const choose=(s:Suggestion)=>{setKind('match');setRid(String(s.receivable_id));setPid(String(s.payable_id));setReference(s.reference);setMessage('Candidate selected. Compare both source records and document why they match.');};
 const start=()=>{if(busyRef.current)return false;busyRef.current=true;setBusy(true);setMessage('');return true;};
 const finish=()=>{busyRef.current=false;setBusy(false);};
 const clear=()=>{setRid('');setPid('');setOriginal('');setSources('');setReference('');setRationale('');setLines([blank(),blank()]);};
 const submit=async(e:React.FormEvent)=>{
  e.preventDefault();if(!edit||busyRef.current)return;
  if(!reference.trim()||!rationale.trim()){setMessage('Evidence reference and rationale are required.');return;}
  let fields:Record<string,unknown>={};
  if(kind==='match'){
   if(!validId(rid)||!validId(pid)||rid===pid){setMessage('Enter two distinct source record IDs.');return;}
   fields={receivable_id:Number(rid),payable_id:Number(pid)};
  }else if(kind==='manual'){
   const ids=sources.split(',').map(v=>v.trim());
   if(ids.length>100||ids.some(v=>!validId(v))||new Set(ids).size!==ids.length){setMessage('Enter 1–100 unique source record IDs, separated by commas.');return;}
   if(lines.length<2||lines.some(l=>!available.some(a=>a.account_code===l.account)||!validMoney(l.debit)||!validMoney(l.credit))||new Set(lines.map(l=>l.account)).size!==lines.length){setMessage('Choose distinct permitted accounts and valid amounts.');return;}
   let dr=BigInt(0),cr=BigInt(0);
   for(const l of lines){const d=minor(l.debit),c=minor(l.credit);if((d>BigInt(0))===(c>BigInt(0))){setMessage('Enter one positive amount per line.');return;}dr+=d;cr+=c;}
   if(dr!==cr||dr===BigInt(0)||dr>BigInt('99999999999999')){setMessage('Adjustments must balance exactly and be within the supported amount.');return;}
   fields={category,source_ids:ids.map(Number),lines:lines.map(l=>({...l,debit:l.debit||'0',credit:l.credit||'0'}))};
  }else{
   if(!/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(original)){setMessage('Enter the original approved adjustment ID.');return;}
   fields={original_id:original};
  }
  const data={period:report.period,kind,reference:reference.trim(),rationale:rationale.trim(),...fields};
  const fingerprint=JSON.stringify(data);
  if(pending.current&&pending.current.fingerprint!==fingerprint){setMessage('A previous request has an uncertain result. Reload and check the journal before submitting changed data.');return;}
  if(!window.confirm('Submit this proposal for independent review? It will not affect reports until approved.'))return;
  if(!start())return;
  try{
   const id=pending.current?.id??crypto.randomUUID();pending.current={fingerprint,id};
   await mutate({id,...data});pending.current=null;clear();setMessage('Proposal submitted. A different corporate accountant must review it.');router.refresh();
  }catch(e){setMessage((e instanceof Error?e.message:'Request failed')+' Check the journal before retrying.');}
  finally{finish();}
 };
 const review=async(entry:Entry,decision:Entry['status'])=>{
  if(!canWrite||busyRef.current||entry.maker===username||entry.status!=='pending'||decided[entry.id]||decision==='pending'||(report.locked&&decision==='approved'))return;
  const note=(reviewNotes[entry.id]??'').trim();if(!note){setMessage('Enter a review explanation first.');return;}
  if(!window.confirm(decision==='approved'?'Approve and apply this group adjustment?':'Reject this proposal?'))return;
  if(!start())return;
  try{await mutate({id:entry.id,decision,note},true);setDecided(d=>({...d,[entry.id]:decision}));setMessage('Decision recorded.');router.refresh();}
  catch(e){setMessage((e instanceof Error?e.message:'Decision failed')+' Reload before retrying an uncertain decision.');}
  finally{finish();}
 };
 return <>
 <section className="panel"><div className="totals"><span>Proposals <strong>{report.total}</strong></span><span>Pending <strong>{report.pending}</strong></span><span>Period <strong>{report.locked?'Locked':'Open'}</strong></span></div>
 {report.locked&&<p className="warning">No proposals or approvals may be posted to this month. Pending proposals may still be rejected by an independent reviewer.</p>}
 <h2>Matching suggestions</h2><p className="muted">Unique shared transaction reference, same month, reciprocal entities and equal opposite movements. A suggestion is not an approved match.</p>
 {report.suggestions_truncated&&<p className="warning">Only the first 100 suggestions are shown. Use reconciliation evidence for additional matches.</p>}
 <div className="table-scroll"><table className="ledger-table"><thead><tr><th>Creditor</th><th>Debtor</th><th>Reference</th><th>Due-from record</th><th>Due-to record</th><th>Signed movement</th>{canWrite&&<th>Action</th>}</tr></thead><tbody>
 {report.suggestions.map(s=><tr key={s.receivable_id+':'+s.payable_id}><td>{s.creditor}</td><td>{s.debtor}</td><td>{s.reference}</td><td>#{s.receivable_id}</td><td>#{s.payable_id}</td><td>{money(s.movement)}</td>{canWrite&&<td><button className="btn" disabled={!edit} onClick={()=>choose(s)}>Use candidate</button></td>}</tr>)}
 </tbody></table></div>{!report.suggestions.length&&<p className="muted">No unique unmatched shared-reference candidates for this month. Manual matching is available after reviewing source evidence.</p>}</section>
 {canWrite&&<section className="panel"><h2>New elimination proposal</h2><form onSubmit={submit}>
 <div className="accounting-controls"><label>Proposal type <select value={kind} disabled={!edit} onChange={e=>setKind(e.target.value as Kind)}><option value="match">Reciprocal source match</option><option value="manual">Noncash manual adjustment</option><option value="reversal">Reverse approved adjustment</option></select></label>
 {kind==='match'?<><label>Due-from record ID <input value={rid} onChange={e=>setRid(e.target.value)} disabled={!edit} inputMode="numeric" required/></label><label>Due-to record ID <input value={pid} onChange={e=>setPid(e.target.value)} disabled={!edit} inputMode="numeric" required/></label></>:kind==='manual'?<><label>Category <select value={category} disabled={!edit} onChange={e=>setCategory(e.target.value as Category)}>{categories.map(c=><option key={c.value} value={c.value}>{c.label}</option>)}</select></label><label>Source record IDs (comma separated) <input value={sources} onChange={e=>setSources(e.target.value)} disabled={!edit} required/></label></>:<label>Original approved adjustment UUID <input value={original} onChange={e=>setOriginal(e.target.value)} disabled={!edit} required/></label>}
 <label>Evidence reference <input value={reference} maxLength={500} onChange={e=>setReference(e.target.value)} disabled={!edit} required/></label><label>Rationale / supporting documentation <textarea value={rationale} maxLength={2000} onChange={e=>setRationale(e.target.value)} disabled={!edit} required/></label></div>
 {kind==='manual'&&<><p className="muted">Use corporate account codes. Cash and reciprocal due-from/due-to accounts are excluded from manual entries. Enter ownership or investment evidence where applicable.</p><div className="table-scroll"><table className="ledger-table"><thead><tr><th>Account</th><th>Debit</th><th>Credit</th><th></th></tr></thead><tbody>{lines.map((l,i)=><tr key={i}><td><select value={l.account} disabled={!edit} onChange={e=>setLines(v=>v.map((x,j)=>i===j?{...x,account:e.target.value}:x))} required><option value="">Select corporate account</option>{available.map(a=><option key={a.account_code} value={a.account_code}>{a.account_code} — {a.account_name}</option>)}</select></td>{(['debit','credit'] as const).map(side=><td key={side}><input aria-label={side+' line '+(i+1)} inputMode="decimal" value={l[side]} disabled={!edit} onChange={e=>setLines(v=>v.map((x,j)=>i===j?{...x,[side]:e.target.value}:x))}/></td>)}<td><button type="button" className="btn" disabled={!edit||lines.length<=2} onClick={()=>setLines(v=>v.filter((_,j)=>j!==i))}>Remove</button></td></tr>)}</tbody></table></div><button type="button" className="btn" disabled={!edit||lines.length>=100} onClick={()=>setLines(v=>[...v,blank()])}>Add line</button></>}
 <div className="journal-actions"><button className="btn primary" type="submit" disabled={!edit}>{busy?'Working…':'Submit for review'}</button></div></form></section>}
 {message&&<p className="feedback" role="status">{message}</p>}
 <section className="panel"><h2>Proposals and approved adjustments</h2>{!report.entries.length&&<p className="muted">No adjustment proposals in this month.</p>}
 {report.entries.map(entry=><article key={entry.id} style={{borderBottom:'1px solid #dbe2ea',padding:'16px 0'}}><div className="table-header"><div><strong>{entry.kind.replaceAll('_',' ')} · {decided[entry.id]??entry.status}</strong><p>{entry.id} · {entry.period}</p></div>{entry.status==='approved'&&entry.kind!=='reversal'&&canWrite&&<button className="btn" disabled={!edit} onClick={()=>{setKind('reversal');setOriginal(entry.id);setReference(entry.reference);setMessage('Original selected. Confirm the reversal period and explain the reason.');}}>Prepare reversal</button>}</div>
 <p>Submitted by {entry.maker} · {entry.submitted_at}</p><p>Reference: {entry.reference} · {entry.request.payload.category??entry.kind}</p><p style={{whiteSpace:'pre-wrap',overflowWrap:'anywhere'}}>{entry.rationale}</p>
 {entry.original_id&&<p>Reverses {entry.original_id}</p>}
 {entry.reviewer&&<p>Reviewed by {entry.reviewer} · {entry.decided_at} · {entry.decision_note}</p>}
 <div className="table-scroll"><table className="ledger-table"><thead><tr><th>Account</th><th>Debit</th><th>Credit</th></tr></thead><tbody>{entry.lines.map((l,i)=><tr key={i}><td>{l.code} — {l.name}</td><td>{money(l.debit)}</td><td>{money(l.credit)}</td></tr>)}</tbody></table></div>
 <details><summary>Supporting source records ({entry.source_ids.length})</summary><div className="table-scroll"><table className="ledger-table"><thead><tr><th>Record / transaction</th><th>Entity / partner</th><th>Account / period</th><th>Debit</th><th>Credit</th><th>Batch</th></tr></thead><tbody>{entry.sources.map(s=><tr key={s.record_id}><td>#{s.record_id} · {s.transaction_id}</td><td>{s.entity} / {s.partner??'—'}</td><td>{s.account} · {s.period}</td><td>{money(s.debit)}</td><td>{money(s.credit)}</td><td>{s.batch_number!==null&&(s.batch_origin==='journal'||s.batch_origin==='import')?<Link className="amount-link" href={'/journal-entries/lookup?'+new URLSearchParams({entity:s.entity,batch:String(s.batch_number),kind:s.batch_origin})}>{s.batch_number}</Link>:s.batch_number??'—'}</td></tr>)}</tbody></table></div></details>
 {canWrite&&entry.status==='pending'&&!decided[entry.id]&&(entry.maker===username?<p className="muted">Awaiting independent reviewer.</p>:<div className="journal-actions"><label>Decision explanation <textarea maxLength={2000} value={reviewNotes[entry.id]??''} disabled={busy} onChange={e=>setReviewNotes(v=>({...v,[entry.id]:e.target.value}))}/></label><button className="btn primary" disabled={busy||report.locked} onClick={()=>void review(entry,'approved')}>Approve</button><button className="btn danger" disabled={busy} onClick={()=>void review(entry,'rejected')}>Reject</button></div>)}</article>)}
 </section></>;
}
