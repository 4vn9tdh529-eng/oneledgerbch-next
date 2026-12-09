'use client';
import {useEffect,useState,useRef} from 'react';
import Link from 'next/link';
type Entity={entity_id:string;name:string};
type Journal={draft_key:string;batch_id:number;revision:number;entity:string;description:string;period:string;
 status:'draft'|'pending_review'|'approved'|'rejected'|'posted';creator:string;counterparty:string|null;
 reviewer:string|null;own:boolean;can_review:boolean;can_reverse:boolean;reverses_batch_id:number|null;
 review_reason:string|null;can_finalize:boolean;can_reopen:boolean;can_comment:boolean;returned?:boolean;can_identify_partner?:boolean;
 lines:{partner_entity?:string|null;account:string;debit:string;credit:string;date:string;notes:string}[];
 history:{action:string;actor:string;at:string;comment:string}[]};
type Action='submit'|'approve'|'reject'|'reopen'|'post'|'comment'|'identify_partner';
export default function ReviewClient({entities,canEdit}:{entities:Entity[];canEdit:boolean}){
 const [entity,setEntity]=useState(entities.length===1?entities[0].entity_id:'');
 const [rows,setRows]=useState<Journal[]>([]);
 const [selected,setSelected]=useState('');
 const [filter,setFilter]=useState('attention');
 const [counterparty,setCounterparty]=useState('');
 const [comment,setComment]=useState('');
 const [reversalDate,setReversalDate]=useState('');
 const [message,setMessage]=useState('');
 const [busy,setBusy]=useState(false);
 const [loading,setLoading]=useState(false);
 const [version,setVersion]=useState(0);
 const working=useRef(false);
 const visible=rows.filter(r=>filter==='all'||(filter==='attention'?['pending_review','approved','rejected'].includes(r.status):r.status===filter));
 const journal=visible.find(r=>r.draft_key===selected);
 const reason=(v:string|null)=>v?v.replaceAll('_',' '):'—';
 useEffect(()=>{
  let active=true;const controller=new AbortController();setRows([]);
  if(!entity){setLoading(false);return;}
  setLoading(true);
  fetch('/api/journal-workflow?'+new URLSearchParams({entity}),{cache:'no-store',signal:controller.signal})
   .then(async response=>{const data=await response.json();if(!response.ok)throw Error(data.error||'Review unavailable');return data.journals as Journal[];})
   .then(data=>{if(active)setRows(data);})
   .catch(error=>{if(active)setMessage(String(error.message||error));}).finally(()=>{if(active)setLoading(false);});
  return()=>{active=false;controller.abort();};
 },[entity,version]);
 const act=async(action:Action)=>{
  if(!journal||journal.entity!==entity||!canEdit||loading||working.current)return;
  if(action==='post'&&!window.confirm('Post this saved journal? Posted entries cannot be edited.'))return;
  if((action==='submit'||action==='identify_partner')&&!counterparty.trim()){setMessage('Enter the counterparty entity ID.');return;}
  if(action==='comment'&&!journal.can_comment)return;
  if(['approve','reject','reopen','comment','identify_partner'].includes(action)&&!comment.trim()){setMessage('Enter a comment.');return;}
  working.current=true;setBusy(true);
  try{
   const response=await fetch('/api/journal-workflow',{method:'POST',headers:{'Content-Type':'application/json'},cache:'no-store',
    body:JSON.stringify({entity,draft_key:journal.draft_key,expected_revision:journal.revision,action,
      counterparty:['submit','identify_partner'].includes(action)?counterparty.trim():null,comment})});
   const data=await response.json();if(!response.ok)throw Error(data.error||'Action failed');
   setComment('');setMessage(action==='comment'?'Comment saved to batch #'+data.batch_id+'.':action==='reject'?'Batch #'+data.batch_id+' returned to the original accountant’s Saved Drafts.':'Batch #'+data.batch_id+' — '+data.status);setVersion(v=>v+1);window.dispatchEvent(new Event('oneledger:review-changed'));
  }catch(error){setMessage(error instanceof Error?error.message:'Action failed. Refresh before retrying.');}
  finally{working.current=false;setBusy(false);}
 };
 const reverse=async()=>{
  if(!journal?.can_reverse||journal.entity!==entity||loading||!reversalDate||working.current||!window.confirm('Create an offsetting reversal draft? The original will remain unchanged.'))return;
  working.current=true;setBusy(true);
  try{
   const response=await fetch('/api/journal-workflow?action=reversal',{method:'POST',headers:{'Content-Type':'application/json'},cache:'no-store',
    body:JSON.stringify({entity,original_key:journal.draft_key,new_key:crypto.randomUUID(),reversal_date:reversalDate})});
   const data=await response.json();if(!response.ok)throw Error(data.error||'Reversal failed');
   setMessage('Reversal draft #'+data.batch_id+' created. Open Journal Entries to inspect it, then submit or post it here.');setVersion(v=>v+1);
  }catch(error){setMessage(error instanceof Error?error.message:'Reversal failed. Refresh before retrying.');}
  finally{working.current=false;setBusy(false);}
 };
 return <><div className="warning">Entries awaiting review are not posted. Resolve accounting exceptions before finalizing. Group elimination review is separate from legal-entity journal approval.</div>
  <div className="panel"><label>Posting entity <select value={entity} disabled={busy} onChange={e=>{setEntity(e.target.value);setRows([]);setSelected('');setComment('');setCounterparty('');setMessage('');}}>
   <option value="">Select entity</option>{entities.map(e=><option key={e.entity_id} value={e.entity_id}>{e.entity_id} — {e.name}</option>)}</select></label>
   <button className="btn" disabled={busy||loading||!entity} onClick={()=>{setMessage('');setVersion(v=>v+1);}}>Refresh</button>
   <label>Status <select value={filter} onChange={e=>{setFilter(e.target.value);setSelected('');setComment('');setCounterparty('');}}><option value="attention">Needs attention</option><option value="pending_review">Pending review</option><option value="approved">Approved</option><option value="rejected">Returned / rejected</option><option value="posted">Posted history</option><option value="all">All accessible journals</option></select></label>
   <div className="table-scroll"><table className="ledger-table"><thead><tr><th>Batch</th><th>Description</th><th>Status</th><th>Review reason</th><th>Counterparty</th><th>Revision</th><th>Action</th></tr></thead>
   <tbody>{visible.map(r=><tr key={r.draft_key}><td><Link className="amount-link" href={'/journal-entries/lookup?'+new URLSearchParams({entity:r.entity,batch:String(r.batch_id),kind:'journal'})}>#{r.batch_id}</Link></td><td>{r.description||'Untitled'}</td><td>{r.status==='rejected'?'Returned for Correction':r.status}</td>
    <td>{reason(r.review_reason)}</td><td>{r.counterparty||'—'}</td><td>{r.revision}</td><td><button className="btn" disabled={busy} onClick={()=>{setSelected(r.draft_key);setComment('');setCounterparty('');}}>Open</button></td></tr>)}</tbody></table></div>
   {loading?<p className="muted" role="status">Loading accessible journals…</p>:entity&&!visible.length&&<p className="muted">No accessible journals in this view.</p>}</div>
   {journal&&<div className="panel"><h2>Batch #{journal.batch_id} · {journal.status==='rejected'?'Returned for Correction':journal.status}</h2>
   <p>{journal.reverses_batch_id?'Reverses batch #'+journal.reverses_batch_id+' · ':''}Entity {journal.entity} · period {journal.period} · created by {journal.creator} · reviewer {journal.reviewer||'—'}</p>
   {journal.review_reason&&<p className="warning">Review reason: {reason(journal.review_reason)}. {journal.status==='pending_review'&&!['intercompany','returned_for_correction'].includes(journal.review_reason)?'Return invalid entries with a correction comment; they cannot be approved as submitted.':''}</p>}
   <div className="table-scroll" role="region" aria-label="Journal lines" tabIndex={0}>
    <table className="ledger-table"><thead><tr><th>Account</th><th>Partner</th><th>Debit</th><th>Credit</th><th>Date</th><th>Notes</th></tr></thead>
    <tbody>{journal.lines.map((l,i)=><tr key={i}><td>{l.account}</td><td>{l.partner_entity??'—'}</td><td>{l.debit}</td><td>{l.credit}</td><td>{l.date}</td><td>{l.notes}</td></tr>)}</tbody></table>
   </div>
   {canEdit&&<div className="journal-actions">
    {journal.own&&journal.status==='draft'&&<Link className="btn" href={'/journal-entries/edit?'+new URLSearchParams({entity:journal.entity,batch:String(journal.batch_id),kind:'journal'})}>Edit saved draft</Link>}
    {journal.can_identify_partner&&<><label>Verified counterparty ID <input value={counterparty} maxLength={6} disabled={busy} onChange={e=>setCounterparty(e.target.value)}/></label><button className="btn" disabled={busy||!counterparty.trim()||!comment.trim()} onClick={()=>{void act('identify_partner');}}>Verify Partner</button></>}
    <label>Comment <textarea maxLength={2000} rows={2} value={comment} disabled={busy} placeholder="Add a note or enter a review decision reason" onChange={e=>setComment(e.target.value)}/></label>
    {journal.can_comment&&<button className="btn" disabled={busy||!comment.trim()} onClick={()=>{void act('comment');}}>Add Comment</button>}
    {journal.status==='pending_review'&&journal.own&&<p className="muted">Independent approval required — you created this journal.</p>}
    {journal.can_review&&<><button className="btn primary" disabled={busy||!!journal.review_reason&&!['intercompany','returned_for_correction'].includes(journal.review_reason)} onClick={()=>{void act('approve');}}>Approve</button>
      <button className="btn danger" disabled={busy} onClick={()=>{void act('reject');}}>Return for Correction</button></>}
    {journal.status==='rejected'&&journal.own&&<Link className="btn" href={'/journal-entries/edit?'+new URLSearchParams({entity:journal.entity,batch:String(journal.batch_id),kind:'journal'})}>Edit returned journal</Link>}
    {journal.can_reopen&&<button className="btn" disabled={busy} onClick={()=>{void act('reopen');}}>Reopen Draft</button>}
    {journal.can_finalize&&<button className="btn primary" disabled={busy||(journal.status==='draft'&&!!counterparty.trim())} onClick={()=>{void act('post');}}>Post Saved Journal</button>}
   </div>}
   {journal.can_reverse&&canEdit&&<div className="journal-actions"><label>Reversal date <input type="date" value={reversalDate} disabled={busy} onChange={e=>setReversalDate(e.target.value)}/></label>
     <button className="btn" disabled={busy||!reversalDate} onClick={()=>{void reverse();}}>Create Reversal Draft</button></div>}
   <h3>Review history</h3><div className="table-scroll" role="region" aria-label="Review history" tabIndex={0}><table className="ledger-table"><thead><tr><th>Action</th><th>Actor</th><th>Time</th><th>Comment</th></tr></thead>
    <tbody>{journal.history.map((h,i)=><tr key={i}><td>{h.action==='comment'?'Comment':h.action}</td><td>{h.actor}</td><td>{h.at}</td><td style={{whiteSpace:'pre-wrap',overflowWrap:'anywhere'}}>{h.comment}</td></tr>)}</tbody></table></div>
   </div>}{message&&<p className="feedback" role="status">{message}</p>}</>;
}
