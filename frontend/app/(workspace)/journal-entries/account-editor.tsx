'use client';
import {useEffect,useId,useMemo,useRef,useState} from 'react';
import type {CustomCellEditorProps} from 'ag-grid-react';

type Account={code:string;name:string;searchTerms?:string[]};
type Props=CustomCellEditorProps & {accounts:Account[]};
const label=(a:Account)=>a.code+' - '+a.name;
const norm=(s:string)=>s.trim().toLocaleLowerCase();
const terms=(a:Account)=>[a.code,a.name,label(a),...(a.searchTerms??[])];

/** The editor emits only exact authorized codes, never the displayed label. */
export default function AccountEditor({value,accounts,onValueChange,stopEditing,api,eventKey}:Props){
 const typed=eventKey?.length===1?eventKey:null;
 const original=accounts.find(a=>a.code===value);
 const [query,setQuery]=useState(typed??(original?label(original):''));
 const [index,setIndex]=useState(0);
 const input=useRef<HTMLInputElement>(null);
 const list=useRef<HTMLDivElement>(null);
 const listId=useId();
 const matches=useMemo(()=>{
  const q=norm(query);
  return accounts.filter(a=>!q||terms(a).some(v=>norm(v).includes(q)))
   .sort((a,b)=>Number(terms(b).some(v=>norm(v)===q))-Number(terms(a).some(v=>norm(v)===q))||a.code.localeCompare(b.code)).slice(0,100);
 },[accounts,query]);
 const active=Math.min(index,Math.max(0,matches.length-1));
 const exact=(q:string)=>{
  const normalized=norm(q);
  if(!normalized)return '';
  const code=accounts.find(a=>norm(a.code)===normalized);
  if(code)return code.code;
  const names=accounts.filter(a=>terms(a).some(v=>norm(v)===normalized));
  return names.length===1?names[0].code:'';
 };
 useEffect(()=>{
  input.current?.focus();
  if(typed===null)input.current?.select();
  else onValueChange(exact(typed));
  // The grid creates one editor instance per editing session.
  // eslint-disable-next-line react-hooks/exhaustive-deps
 },[]);
 useEffect(()=>{list.current?.querySelector('[aria-selected="true"]')?.scrollIntoView({block:'nearest'});},[active,query]);
 const update=(q:string)=>{setQuery(q);setIndex(0);onValueChange(exact(q));};
 const choose=(account:Account)=>{onValueChange(account.code);};
 // AG Grid's native popup listener runs before React's delegated bubbling listener.
 // Handle keys at the input itself, before they reach the popup. Commit the code
 // before invoking grid navigation; never send the same key back through the popup.
 useEffect(()=>{
  const el=input.current;
  if(!el)return;
  const handle=(event:KeyboardEvent)=>{
   event.stopPropagation();
   if(event.isComposing)return;
   if(event.key==='ArrowDown'||event.key==='ArrowUp'){
    event.preventDefault();
    setIndex(i=>Math.max(0,Math.min(matches.length-1,i+(event.key==='ArrowDown'?1:-1))));return;
   }
   if(event.key==='Escape'){
    event.preventDefault();api.stopEditing(true);return;
   }
   if(event.key==='Enter'||event.key==='Tab'){
    event.preventDefault();
    if(query.trim()&&!matches[active])return;
    onValueChange(query.trim()?matches[active].code:'');
    stopEditing(true);
    if(event.key==='Tab'){
     if(event.shiftKey)api.tabToPreviousCell();else api.tabToNextCell();
    }
   }
  };
  el.addEventListener('keydown',handle);
  return()=>el.removeEventListener('keydown',handle);
 },[active,api,matches,onValueChange,query,stopEditing]);
 return <div style={{background:'#fff',color:'#223147',padding:8,minWidth:300,maxWidth:460,border:'1px solid #cbd5e1',borderRadius:6}}>
  <input ref={input} role="combobox" aria-label="Search account code or description" aria-expanded="true"
   aria-controls={listId} aria-autocomplete="list" aria-activedescendant={matches.length?listId+'-'+active:undefined}
   value={query} placeholder="Type account code or description" style={{width:'100%'}}
   onChange={e=>update(e.target.value)}/>
  <div id={listId} ref={list} role="listbox" style={{maxHeight:240,overflowY:'auto',marginTop:4}}>
   {matches.map((a,i)=><div key={a.code} id={listId+'-'+i} role="option" aria-selected={i===active}
    style={{padding:'7px 8px',cursor:'pointer',background:i===active?'#e8f0f8':'#fff'}}
    onMouseDown={e=>e.preventDefault()} onMouseEnter={()=>setIndex(i)}
    onClick={()=>{choose(a);stopEditing();}}>{label(a)}</div>)}
   {!matches.length&&<p style={{padding:8}}>No matching authorized accounts.</p>}
  </div>
 </div>;
}
