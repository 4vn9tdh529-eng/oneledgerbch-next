'use client';
import {useState} from 'react';
import Link from 'next/link';
export default function DashboardFilters({entities,entity,end,basis}:{entities:{entity_id:string;name:string}[];entity:string;end:string;basis:'combined'|'adjusted'}){
 const [choice,setChoice]=useState(entity),[month,setMonth]=useState(end),[selectedBasis,setBasis]=useState(basis);
 return <form action="/dashboard" method="GET" className="panel accounting-controls dashboard-filters">
 <label>Reporting entity <select name="entity" value={choice} required onChange={e=>{setChoice(e.target.value);setBasis('combined');}}>{entities.map(e=><option key={e.entity_id} value={e.entity_id}>{e.entity_id} — {e.name}</option>)}</select></label>
 <label>Through month <input name="end" type="month" value={month} onChange={e=>setMonth(e.target.value)}/></label>
 {choice==='509000'&&<label>Reporting basis <select name="basis" value={selectedBasis} onChange={e=>setBasis(e.target.value as 'combined'|'adjusted')}><option value="combined">Before eliminations</option><option value="adjusted">After approved adjustments</option></select></label>}
 <button className="btn primary" type="submit" disabled={!entities.length}>Apply filters</button>
 <Link className="btn" href={'/dashboard?'+new URLSearchParams({entity:choice,...(choice==='509000'?{basis:selectedBasis}:{})})}>Latest available period</Link>
 <span className="muted">Blank month selects the latest available posted period.</span></form>;
}
