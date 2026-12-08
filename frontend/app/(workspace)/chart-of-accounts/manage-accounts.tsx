'use client';
import {useEffect,useRef,useState} from 'react';
import {useRouter} from 'next/navigation';
type Category='Assets'|'Liabilities'|'Equity'|'Revenue'|'Expenses';
type Account={code:string;name:string;category:Category;normal_balance:'Debit'|'Credit';active:boolean;intercompany:boolean;revision:number};
const blank:Account={code:'',name:'',category:'Assets',normal_balance:'Debit',active:true,intercompany:false,revision:0};
export default function ManageAccounts(){
 const router=useRouter();
 const [rows,setRows]=useState<Account[]>([]);
 const [current,setCurrent]=useState<Account>(blank);
 const [available,setAvailable]=useState(false);
 const [message,setMessage]=useState('');
 const [busy,setBusy]=useState(false);
 const [version,setVersion]=useState(0);
 const working=useRef(false);
 useEffect(()=>{
  let active=true;setAvailable(false);
  fetch('/api/corporate-account-management',{cache:'no-store'}).then(async response=>{
   const data=await response.json();if(!response.ok)throw Error(data.error||'Account management unavailable');return data.accounts as Account[];
  }).then(data=>{if(active){setRows(data);setAvailable(true);}}).catch(error=>{if(active)setMessage(String(error.message||error));});
  return()=>{active=false;};
 },[version]);
 const save=async()=>{
  if(!available||working.current)return;
  if(!current.active&&!window.confirm('Deactivate this account? It will not be available for new posting; existing history is retained.'))return;
  working.current=true;setBusy(true);
  try{
   const {revision,...fields}=current;
   const response=await fetch('/api/corporate-account-management',{method:'POST',headers:{'Content-Type':'application/json'},
    body:JSON.stringify({...fields,expected_revision:revision}),cache:'no-store'});
   const data=await response.json();if(!response.ok)throw Error(data.error||'Save failed');
   setMessage('Account '+data.code+' saved. Updating the reference chart.');setCurrent(blank);setVersion(v=>v+1);router.refresh();
  }catch(error){setMessage(error instanceof Error?error.message:'Save failed');}finally{working.current=false;setBusy(false);}
 };
 const update=(fields:Partial<Account>)=>setCurrent(old=>({...old,...fields}));
 return <div className="panel"><h2>Administrator account management</h2><p className="muted">Create accounts or edit descriptions and active status. Account codes and existing classifications are immutable.</p>
 <button className="btn" disabled={!available||busy} onClick={()=>setCurrent(blank)}>New account</button>
 <button className="btn" disabled={busy} onClick={()=>{setCurrent(blank);setMessage('');setVersion(v=>v+1);router.refresh();}}>Refresh management</button>
 {available&&<><label>Existing account <select value={current.revision?current.code:''} disabled={busy} onChange={e=>setCurrent(rows.find(r=>r.code===e.target.value)||blank)}>
 <option value="">New account</option>{rows.map(a=><option key={a.code} value={a.code}>{a.code} — {a.name}</option>)}</select></label>
 <div className="journal-actions">
 <label>Code <input value={current.code} maxLength={128} disabled={busy||current.revision>0} onChange={e=>update({code:e.target.value})}/></label>
 <label>Description <input value={current.name} maxLength={200} disabled={busy} onChange={e=>update({name:e.target.value})}/></label>
 <label>Category <select value={current.category} disabled={busy||current.revision>0} onChange={e=>update({category:e.target.value as Category})}>
 {['Assets','Liabilities','Equity','Revenue','Expenses'].map(c=><option key={c}>{c}</option>)}</select></label>
 <label>Normal balance <select value={current.normal_balance} disabled={busy||current.revision>0} onChange={e=>update({normal_balance:e.target.value as Account['normal_balance']})}><option>Debit</option><option>Credit</option></select></label>
 <label><input type="checkbox" checked={current.intercompany} disabled={busy||current.revision>0} onChange={e=>update({intercompany:e.target.checked})}/> Intercompany account</label>
 <label><input type="checkbox" checked={current.active} disabled={busy} onChange={e=>update({active:e.target.checked})}/> Active</label>
 <button className="btn primary" disabled={busy} onClick={()=>{void save();}}>Save Account</button></div></>}
 {message&&<p className="feedback" role="status">{message}</p>}</div>;
}
