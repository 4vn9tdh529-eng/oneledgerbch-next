'use client';
import {useState,useEffect,useRef} from 'react';
import Link from 'next/link';
import {useRouter} from 'next/navigation';
import Pagination from './pagination';
import ImportBatches from './import-batches';
import JournalClient from '../app/(workspace)/journal-entries/journal-client';
import type {JournalCatalog} from '../lib/accounting';
type Batch={kind:'journal'|'import';batch_id:number;entity:string;creator:string;created:string;period:string;status:string;description:string|null;draft_key:string|null;editable:boolean};
type Row={id:number;transaction_id:string|null;account:string|null;debit:string;credit:string;date:string;notes:string|null;partner:string|null};
type History={action:string;actor:string;at:string;comment?:string};
type Group={group_no:number;transaction_id:string;status:string;rows:{source_line:number;raw:Record<string,string>;corporate_code?:string|null;resolved_counterparty:string|null}[];history:History[]};
type Detail={batch_id:number;entity:string;status:string;rows?:Row[];groups?:Group[];history?:History[]};
type Filters={batch:string;entity:string;creator:string;period:string;status:string;transaction:string};
const empty:Filters={batch:'',entity:'',creator:'',period:'',status:'',transaction:''};
const statusLabels:Record<string,string>={draft:'Saved Draft',rejected:'Returned',partial:'Partially Posted',pending_review:'Pending Review',posted:'Posted',approved:'Approved',blocked:'Blocked',dismissed:'Dismissed'};
const label=(s:string)=>statusLabels[s]??s.replaceAll('_',' ');
const editUrl=(b:Batch)=>'/journal-entries/edit?'+new URLSearchParams({entity:b.entity,batch:String(b.batch_id),kind:b.kind});
export default function JournalSearch({catalog,actor,edit,initialBatch,initialEntity,initialKind,initialPeriod,initialStatus,initialCreator,saved=false}:{catalog:JournalCatalog;actor:string;edit:boolean;initialBatch?:number;initialEntity?:string;initialKind?:'journal'|'import';initialPeriod?:string;initialStatus?:string;initialCreator?:string;saved?:boolean}){
 const router=useRouter();
 const [filters,setFilters]=useState<Filters>({...empty,period:initialPeriod??'',status:initialStatus??'',creator:initialCreator??'',batch:initialBatch?String(initialBatch):'',entity:initialEntity??(catalog.entities.length===1?catalog.entities[0].entity_id:'')});
 const [applied,setApplied]=useState(filters);
 const [page,setPage]=useState(0);const [size,setSize]=useState(10);
 const [batches,setBatches]=useState<Batch[]>([]);const [total,setTotal]=useState(0);
 const [selected,setSelected]=useState<Batch|null>(null);const [detail,setDetail]=useState<Detail|null>(null);
 const [error,setError]=useState('');const [busy,setBusy]=useState(false);
 const [linePage,setLinePage]=useState(0);const [lineSize,setLineSize]=useState(10);
 const [group,setGroup]=useState<number|null>(null);
 const [reversalDate,setReversalDate]=useState('');const [reversing,setReversing]=useState(false);const [notice,setNotice]=useState('');
 const auto=useRef(false);
 useEffect(()=>{
  let active=true;setBusy(true);setError('');
  const q=new URLSearchParams({edit:String(edit),offset:String(page*size),limit:String(size)});
  for(const [key,value] of Object.entries(applied))if(value)q.set(key,value);
  fetch('/api/journal-search?'+q,{cache:'no-store'}).then(async res=>{const data=await res.json();if(!res.ok)throw Error(data.error||'Search failed');return data as {batches:Batch[];total:number};}).then(data=>{
   if(!active)return;setBatches(data.batches);setTotal(data.total);
   if(!auto.current&&initialBatch&&initialEntity&&initialKind){auto.current=true;setSelected(data.batches.find(b=>b.batch_id===initialBatch&&b.entity===initialEntity&&b.kind===initialKind)??null);}
  }).catch(e=>{if(active){setError(e.message);setBatches([]);setTotal(0);}}).finally(()=>{if(active)setBusy(false);});
  return()=>{active=false;};
 },[applied,page,size,edit,initialBatch,initialEntity,initialKind]);
 useEffect(()=>{
  let active=true;setDetail(null);setGroup(null);setLinePage(0);setReversalDate('');setNotice('');
  if(!selected||edit)return;
  fetch('/api/journal-search?'+new URLSearchParams({detail:'1',entity:selected.entity,batch:String(selected.batch_id),kind:selected.kind}),{cache:'no-store'}).then(async r=>{const d=await r.json();if(!r.ok)throw Error(d.error||'Batch unavailable');return d as Detail;}).then(d=>{if(active)setDetail(d);}).catch(e=>{if(active)setError(e.message);});
  return()=>{active=false;};
 },[selected,edit]);
 const field=(key:keyof Filters,value:string)=>setFilters(f=>({...f,[key]:value}));
 const chosen=detail?.groups?.find(g=>g.group_no===group);
 const rows:Row[]=chosen?.status==='posted'
  ?(detail?.rows??[]).filter(r=>r.transaction_id===chosen.transaction_id)
  :chosen?chosen.rows.map(r=>({id:r.source_line,transaction_id:chosen.transaction_id,account:catalog.mode==='corporate'?r.corporate_code??r.raw.account_code:r.raw.account_code,debit:r.raw.debit_amount,credit:r.raw.credit_amount,date:r.raw.transaction_date,notes:r.raw.notes,partner:r.resolved_counterparty}))
  :detail?.groups?[]:detail?.rows??[];
 const reverse=async()=>{
  if(!selected||!reversalDate||reversing||!catalog.can_edit||catalog.mode!=='corporate')return;
  const manual=selected.kind==='journal';
  if(manual?(!selected.draft_key||selected.status!=='posted'):chosen?.status!=='posted')return;
  if(!window.confirm('Create a reversal draft? Original posted records remain unchanged.'))return;
  setReversing(true);setError('');
  try{
    const payload=manual?{entity:selected.entity,original_key:selected.draft_key,new_key:crypto.randomUUID(),reversal_date:reversalDate}:{entity:selected.entity,batch_id:selected.batch_id,transaction_id:chosen?.transaction_id,new_key:crypto.randomUUID(),reversal_date:reversalDate};
    const res=await fetch(manual?'/api/journal-workflow?action=reversal':'/api/import-reversal',{method:'POST',headers:{'Content-Type':'application/json'},cache:'no-store',body:JSON.stringify(payload)});
    const data=await res.json();if(!res.ok)throw Error(data.error||'Reversal failed');
    setNotice('Reversal draft #'+data.batch_id+' created.');
    router.push('/journal-entries/edit?'+new URLSearchParams({entity:selected.entity,batch:String(data.batch_id),kind:'journal'}),{scroll:false});
  }catch(e){setError(e instanceof Error?e.message:'Reversal failed');}finally{setReversing(false);}
 };
 const open=(b:Batch)=>{setSelected(b);};
 return <><div className="heading-line"><div><div className="eyebrow">ACCOUNTING / GENERAL JOURNAL</div><h1>{edit?'Edit Journal Entry':'Look Up Journal Entry'}</h1><p className="muted">{edit?'Find your editable journal batches and request posting.':'Search authorized posted and unposted journal batches.'}</p></div></div>
 <section className="panel"><form onSubmit={e=>{e.preventDefault();setSelected(null);setPage(0);setApplied({...filters});}}><div className="accounting-controls">
 <label>Batch Number <input inputMode="numeric" pattern="[0-9]*" value={filters.batch} onChange={e=>field('batch',e.target.value)}/></label>
 <label>Entity ID <input inputMode="numeric" maxLength={6} pattern="[0-9]{6}" value={filters.entity} onChange={e=>field('entity',e.target.value)}/></label>
 <label>Created By <input value={filters.creator} onChange={e=>field('creator',e.target.value)}/></label>
 <label>Posting Period <input type="month" value={filters.period} onChange={e=>field('period',e.target.value)}/></label>
 <label>Transaction ID <input value={filters.transaction} onChange={e=>field('transaction',e.target.value)}/></label>
 <label>Status <select value={filters.status} onChange={e=>field('status',e.target.value)}><option value="">All</option>{(edit?['draft','rejected','blocked','partial']:['draft','rejected','blocked','pending_review','approved','partial','posted','dismissed']).map(s=><option key={s} value={s}>{label(s)}</option>)}</select></label>
 <button className="btn primary" type="submit" disabled={busy}>Search</button><button className="btn" type="button" disabled={busy} onClick={()=>{setFilters({...empty});setApplied({...empty});setPage(0);setSelected(null);}}>Clear</button>
 </div></form>{error&&<p className="warning" role="alert">{error}</p>}
 <div className="table-scroll"><table className="ledger-table"><thead><tr><th>Batch #</th><th>Entity ID</th><th>Created By</th><th>Created</th><th>Period</th><th>Status</th><th>Description</th></tr></thead><tbody>{batches.map(b=><tr key={b.kind+':'+b.entity+':'+b.batch_id}><td><button type="button" className="btn" onClick={()=>open(b)}>{b.batch_id}</button></td><td>{b.entity}</td><td>{b.creator}</td><td>{b.created?.slice(0,10)}</td><td>{b.period}</td><td>{label(b.status)}</td><td>{b.description??'—'}</td></tr>)}</tbody></table></div>
 {!batches.length&&<p className="muted">{busy?'Searching…':'No matching journal batches.'}</p>}
 <Pagination total={total} page={page} size={size} onPage={setPage} onSize={n=>{setSize(n);setPage(0);}} disabled={busy}/></section>
 {selected&&edit&&selected.kind==='journal'&&selected.draft_key&&<JournalClient key={selected.draft_key} username={actor} catalog={catalog} initialEntity={selected.entity} initialKey={selected.draft_key}/>}
 {selected&&edit&&selected.kind==='import'&&<ImportBatches key={selected.entity+':'+selected.batch_id} entities={catalog.entities} selectedEntity={selected.entity} initialBatch={selected.batch_id} actor={actor} canEdit={catalog.can_edit} editOnly saved={saved}/>}
 {selected&&!edit&&<section className="panel"><div className="table-header"><div><strong>Batch #{selected.batch_id} — {selected.entity}</strong><p>{label(selected.status)} · {selected.creator}</p></div>{selected.editable&&<Link className="btn" href={editUrl(selected)}>Edit</Link>}</div>
 {!detail?<p>Loading details…</p>:<>{detail.groups&&<label>Transaction <select value={group??''} onChange={e=>{setGroup(e.target.value?Number(e.target.value):null);setLinePage(0);}}><option value="">Select transaction</option>{detail.groups.map(g=><option key={g.group_no} value={g.group_no}>{g.transaction_id||'(missing ID)'} — {label(g.status)}</option>)}</select></label>}
 <div className="table-scroll"><table className="ledger-table"><thead><tr><th>Transaction ID</th><th>Account</th><th>Debit</th><th>Credit</th><th>Date</th><th>Partner</th><th>Notes</th></tr></thead><tbody>{rows.slice(linePage*lineSize,(linePage+1)*lineSize).map(r=><tr key={r.id}><td>{r.transaction_id??'—'}</td><td>{r.account??'—'}</td><td>{r.debit}</td><td>{r.credit}</td><td>{r.date}</td><td>{r.partner??'—'}</td><td>{r.notes??'—'}</td></tr>)}</tbody></table></div>
 <Pagination total={rows.length} page={linePage} size={lineSize} onPage={setLinePage} onSize={n=>{setLineSize(n);setLinePage(0);}}/>
 {catalog.can_edit&&catalog.mode==='corporate'&&((selected.kind==='journal'&&selected.status==='posted'&&selected.draft_key)||(selected.kind==='import'&&chosen?.status==='posted'))&&<div className="journal-actions"><label>Reversal date <input type="date" value={reversalDate} onChange={e=>setReversalDate(e.target.value)} disabled={reversing}/></label><button className="btn" disabled={reversing||!reversalDate} onClick={()=>void reverse()}>Create Reversal Draft</button></div>}
 {notice&&<p role="status">{notice}</p>}<h3>Audit History</h3>{(chosen?.history??detail.history??[]).map((h,i)=><p key={i}>{h.at} · {h.actor} · {label(h.action)} {h.comment??''}</p>)}
 </>}</section>}
 </>;
}
