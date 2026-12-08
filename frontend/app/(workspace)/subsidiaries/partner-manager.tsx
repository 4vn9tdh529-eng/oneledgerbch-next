'use client';
import {useEffect,useState} from 'react';
type Entity={id:string;name:string};
type Partner={entity_id:string;code:string;name:string;aliases:string[]};
export default function PartnerManager({entities}:{entities:Entity[]}){
 const [origin,setOrigin]=useState('');const [partner,setPartner]=useState('');const [alias,setAlias]=useState('');
 const [rows,setRows]=useState<Partner[]>([]);const [version,setVersion]=useState(0);
 const [busy,setBusy]=useState(false);const [message,setMessage]=useState('');
 useEffect(()=>{let active=true;setRows([]);if(!origin)return;
  fetch('/api/journal-workflow?'+new URLSearchParams({action:'partners',entity:origin}),{cache:'no-store'})
   .then(async res=>{if(!res.ok)throw Error('Partner mappings unavailable');return res.json();})
   .then(data=>{if(active)setRows(data.partners);}).catch(e=>{if(active)setMessage(String(e.message));});
  return()=>{active=false;};
 },[origin,version]);
 const save=async()=>{if(busy||!origin||!partner||!alias.trim())return;setBusy(true);
  try{const res=await fetch('/api/journal-workflow?action=partner-alias',{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({origin_entity:origin,partner_entity:partner,alias_code:alias.trim()})});
   const data=await res.json();if(!res.ok)throw Error(data.error||'Mapping failed');
   setMessage('Partner alias saved.');setAlias('');setVersion(v=>v+1);
  }catch(e){setMessage(e instanceof Error?e.message:'Mapping failed');}finally{setBusy(false);}
 };
 return <div className="panel"><h2>Intercompany Partner Mapping</h2><p className="muted">Each entity has a stable OneLedger partner code. Map optional local ERP vendor or customer identifiers for the originating subsidiary. Existing aliases cannot be silently reassigned.</p>
  <div className="journal-actions"><label>Originating subsidiary <select value={origin} disabled={busy} onChange={e=>{setOrigin(e.target.value);setPartner('');setMessage('');}}><option value="">Select subsidiary</option>{entities.map(e=><option key={e.id} value={e.id}>{e.id} — {e.name}</option>)}</select></label>
   <label>Partner <select value={partner} disabled={busy||!origin} onChange={e=>setPartner(e.target.value)}><option value="">Select partner</option>{rows.map(p=><option key={p.entity_id} value={p.entity_id}>{p.code} — {p.entity_id} — {p.name}</option>)}</select></label>
   <label>Local ERP identifier <input maxLength={64} value={alias} disabled={busy||!origin} onChange={e=>setAlias(e.target.value.toUpperCase())}/></label>
   <button className="btn primary" disabled={busy||!origin||!partner||!alias.trim()} onClick={()=>{void save();}}>Add Mapping</button></div>
  {message&&<p className="feedback" role="status">{message}</p>}
  {origin&&<table className="ledger-table"><thead><tr><th>Subsidiary</th><th>Partner code</th><th>Local ERP aliases</th></tr></thead><tbody>{rows.map(p=><tr key={p.entity_id}><td>{p.entity_id} — {p.name}</td><td>{p.code}</td><td>{p.aliases.join(', ')||'—'}</td></tr>)}</tbody></table>}
 </div>;
}
