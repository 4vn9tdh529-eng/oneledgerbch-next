'use client';
import { useEffect, useMemo, useRef, useState } from 'react';
import { AgGridReact } from 'ag-grid-react';
import { AllCommunityModule, ModuleRegistry, themeQuartz, type ColDef, type CellValueChangedEvent } from 'ag-grid-community';
import { CirclePlus, Save, Trash2 } from 'lucide-react';
import type { JournalCatalog } from '../../../lib/accounting';

ModuleRegistry.registerModules([AllCommunityModule]);
const gridTheme = themeQuartz.withParams({accentColor:'#315779',backgroundColor:'#ffffff',headerBackgroundColor:'#f1f5f9',foregroundColor:'#223147',fontSize:13,spacing:7,rowBorder:true});
type Line = {id:number; subsidiary:string; account:string; debit:string; credit:string; notes:string; date:string};
type Account = {code:string; name:string};
const today = () => new Date().toLocaleDateString('en-CA');
const blank = (id:number, entity:string):Line => ({id, subsidiary:entity, account:'', debit:'', credit:'', notes:'', date:today()});
const initial = (entity:string) => Array.from({length:25},(_,i)=>blank(i+1,entity));
const MAX_MINOR = 99_999_999_999_999;
function minor(value:string):number|null {
  if (value === '') return 0;
  if (!/^(?:0|[1-9][0-9]{0,11})(?:\.[0-9]{1,2})?$/.test(value)) return null;
  const [whole, fraction=''] = value.split('.');
  return Number(whole)*100 + Number(fraction.padEnd(2,'0'));
}
const currency = (cents:number) => (cents/100).toLocaleString('en-US',{style:'currency',currency:'USD'});

function validDraft(value:unknown, entity:string):value is Line[] {
  if (!Array.isArray(value) || value.length < 1 || value.length > 1000) return false;
  const ids = new Set<number>();
  return value.every(row=>{
    if (!row || typeof row !== 'object' || !Number.isSafeInteger(row.id) || row.id < 1 || row.id > 1000 ||
        ids.has(row.id) || row.subsidiary !== entity ||
        !['account','debit','credit','notes','date'].every(key=>typeof row[key] === 'string')) return false;
    ids.add(row.id);
    return true;
  });
}

export default function JournalClient({username,catalog}:{username:string;catalog:JournalCatalog}){
  const [entity,setEntity] = useState(()=>catalog.entities.length===1 ? catalog.entities[0].entity_id :
    catalog.entities.find(e=>e.entity_id==='992580')?.entity_id ?? '');
  const selected = catalog.entities.find(e=>e.entity_id===entity);
  const accounts = selected?.catalog_key ? catalog.catalogs[selected.catalog_key] ?? [] : [];
  return <>
    <div className="heading-line"><div><div className="eyebrow">ACCOUNTING / GENERAL JOURNAL</div><h1>Journal Entries</h1>
      <p className="muted">Authorized entity accounts · {catalog.mode==='corporate'?'Corporate chart':'Local ERP chart'}</p></div>
      <span className="pill">LOCAL DRAFTS ONLY</span></div>
    <div className="warning"><strong>Safe migration mode.</strong> Account selection reads approved reference data. Drafts are browser-local; posting and review are not enabled.</div>
    <div className="panel"><label htmlFor="journal-entity"><strong>Posting entity</strong></label>{' '}
      <select id="journal-entity" value={selected?.entity_id ?? ''} disabled={catalog.entities.length<=1}
        onChange={e=>{if(!catalog.can_edit || !selected || window.confirm('Switch entity? Unsaved worksheet changes will be discarded. Saved local drafts are retained.'))setEntity(e.target.value);}}>
        <option value="">Select authorized entity</option>
        {catalog.entities.map(e=><option key={e.entity_id} value={e.entity_id}>{e.entity_id} — {e.name}</option>)}
      </select>
      <p className="muted">{catalog.entities.length===0?'No posting entities are assigned. Contact an administrator.':
        !selected?'Select an entity to open its worksheet.':selected.catalog_key===null?'No ERP tier configured for this entity. Contact an administrator.':
        accounts.length+' available account codes · '+(catalog.can_edit?'One entity per worksheet':'Viewer access; editing disabled')}</p>
    </div>
    {selected && selected.catalog_key && <Worksheet key={selected.entity_id+':'+selected.catalog_key} username={username}
      entity={selected.entity_id} catalogKey={selected.catalog_key} accounts={accounts} readOnly={!catalog.can_edit||accounts.length===0}/>}
  </>;
}

function Worksheet({username,entity,catalogKey,accounts,readOnly}:{username:string;entity:string;catalogKey:string;accounts:Account[];readOnly:boolean}){
  const storageKey = ['oneledger_v2_local_journal_draft',username,entity,catalogKey].map(encodeURIComponent).join(':');
  const [rows,setRows] = useState<Line[]>(()=>initial(entity));
  const [message,setMessage] = useState('');
  const [hydrated,setHydrated] = useState(false);
  const grid = useRef<AgGridReact<Line>>(null);
  const names = useMemo(()=>new Map(accounts.map(a=>[a.code,a.name])),[accounts]);
  const codes = useMemo(()=>['',...accounts.map(a=>a.code)],[accounts]);
  const editable = !readOnly && hydrated;
  useEffect(()=>{
    if (readOnly) {setRows(initial(entity));setHydrated(true);return;}
    try{
      const raw = window.localStorage.getItem(storageKey);
      if(raw){
        const saved:unknown=JSON.parse(raw);
        if(validDraft(saved,entity)){
          setRows(saved);
          setMessage('Entity-specific local draft restored. Verify current account selections before saving.');
        }else setMessage('Stored draft is incompatible; it has not been loaded or modified.');
      }
    }catch{setMessage('Local draft storage is unavailable.');}
    setHydrated(true);
  },[storageKey,entity,readOnly]);
  const onCellValueChanged = (event:CellValueChangedEvent<Line>)=>{
    if(!editable || !event.data)return;
    const updated={...event.data};
    setRows(old=>old.map(row=>row.id===updated.id?updated:row));
    setMessage('Unsaved changes');
  };
  const cols = useMemo<ColDef<Line>[]>(()=>[
    {field:'subsidiary',headerName:'Subsidiary ID',minWidth:135,width:155,editable:false},
    {field:'account',headerName:'Account',minWidth:140,width:160,cellDataType:false,cellEditor:'agSelectCellEditor',
      cellEditorParams:{values:codes}, tooltipValueGetter:p=>names.get(String(p.value??''))??'Choose an approved account code'},
    {headerName:'Description',minWidth:245,flex:2,editable:false,cellClass:'readonly-cell',
      valueGetter:p=>p.data?.account ? names.get(p.data.account)??'Account unavailable' : ''},
    {field:'debit',headerName:'Debit',minWidth:125,width:145,type:'numericColumn',cellDataType:false,
      valueParser:p=>String(p.newValue??'')},
    {field:'credit',headerName:'Credit',minWidth:125,width:145,type:'numericColumn',cellDataType:false,
      valueParser:p=>String(p.newValue??'')},
    {field:'notes',headerName:'Notes',minWidth:195,flex:2,cellDataType:false},
    {field:'date',headerName:'Date',minWidth:125,width:145,cellDataType:false},
  ],[codes,names]);
  const totals=useMemo(()=>{
    let debit=0,credit=0,valid=true;
    for(const row of rows){
      const d=minor(row.debit),c=minor(row.credit);
      if(d===null||c===null){valid=false;continue;}
      debit+=d;credit+=c;
      if(debit>MAX_MINOR||credit>MAX_MINOR){valid=false;break;}
    }
    return {debit,credit,valid};
  },[rows]);
  const add=()=>{
    if(!editable)return;
    setRows(old=>{
      const max=Math.max(0,...old.map(r=>r.id));
      return [...old,...Array.from({length:Math.min(25,1000-max)},(_,i)=>blank(max+i+1,entity))];
    });
  };
  const save=()=>{
    if(!editable||!grid.current)return;
    grid.current.api.stopEditing();
    const all:Line[]=[];
    grid.current.api.forEachNode(node=>{if(node.data)all.push({...node.data});});
    if(!validDraft(all,entity)){setMessage('Worksheet data is invalid.');return;}
    let debit=0,credit=0,used=0;
    for(const [index,row] of all.entries()){
      if(!row.account&&!row.notes.trim()&&row.debit===''&&row.credit==='')continue;
      if(!names.has(row.account)){setMessage('Line '+(index+1)+': choose an available account.');return;}
      const d=minor(row.debit),c=minor(row.credit);
      if(d===null||c===null||(d>0)===(c>0)){setMessage('Line '+(index+1)+': enter exactly one positive debit or credit with up to two decimal places.');return;}
      debit+=d;credit+=c;used++;
      if(debit>MAX_MINOR||credit>MAX_MINOR){setMessage('Journal totals exceed the supported amount.');return;}
    }
    if(used<2||debit!==credit){setMessage('Enter at least two balanced lines before saving this local draft.');return;}
    try{window.localStorage.setItem(storageKey,JSON.stringify(all));setRows(all);setMessage('Draft saved in this browser only — NOT posted or saved to Supabase.');}
    catch{setMessage('Could not save locally: browser storage is unavailable.');}
  };
  const clear=()=>{
    if(!editable||!window.confirm('Clear this entity’s local worksheet and saved draft?'))return;
    try{window.localStorage.removeItem(storageKey);setRows(initial(entity));setMessage('Local worksheet cleared.');}
    catch{setMessage('Could not remove the saved draft.');}
  };
  return <div className="panel journal"><div className="table-header"><div><strong>Journal worksheet — {entity}</strong>
    <p>{readOnly?'Read-only worksheet or no active accounts.':'Choose an account code from the dropdown. Add rows as needed.'}</p></div>
    <span className="environment">{hydrated?'LOCAL DRAFT':'LOADING'}</span></div>
    <div className="grid-wrap"><AgGridReact<Line> ref={grid} theme={gridTheme} rowData={rows} columnDefs={cols}
      getRowId={p=>String(p.data.id)} defaultColDef={{editable,resizable:true,sortable:false}}
      rowHeight={38} headerHeight={42} singleClickEdit stopEditingWhenCellsLoseFocus onCellValueChanged={onCellValueChanged}/></div>
    <div className="totals">{totals.valid?<><span>Debit Total <strong>{currency(totals.debit)}</strong></span>
      <span>Credit Total <strong>{currency(totals.credit)}</strong></span><span className={totals.debit===totals.credit?'balanced':'unbalanced'}>Difference <strong>{currency(totals.debit-totals.credit)}</strong></span></>:<span className="unbalanced">Invalid amount or total exceeds limit.</span>}</div>
    <div className="journal-actions"><button disabled={!editable||rows.length>=1000} className="btn" onClick={add}><CirclePlus size={17}/> Add 25 Rows</button>
      <button disabled={!editable} className="btn danger" onClick={clear}><Trash2 size={16}/> Clear Worksheet</button><span className="grow"/>
      <button disabled={!editable} className="btn primary" onClick={save}><Save size={16}/> Save Draft</button></div>
    {message&&<p className="feedback" role="status">{message}</p>}
    </div>;
}
