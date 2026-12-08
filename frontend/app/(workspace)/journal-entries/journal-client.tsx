'use client';
import { useEffect, useMemo, useRef, useState } from 'react';
import { AgGridReact } from 'ag-grid-react';
import { AllCommunityModule, ModuleRegistry, themeQuartz, type ColDef, type CellValueChangedEvent } from 'ag-grid-community';
import { CirclePlus, Save, Trash2 } from 'lucide-react';
import type { JournalCatalog } from '../../../lib/accounting';
import AccountEditor from './account-editor';

ModuleRegistry.registerModules([AllCommunityModule]);
const gridTheme = themeQuartz.withParams({accentColor:'#315779',backgroundColor:'#ffffff',headerBackgroundColor:'#f1f5f9',foregroundColor:'#223147',fontSize:13,spacing:7,rowBorder:true});
type Line = {id:number; subsidiary:string; account:string; debit:string; credit:string; notes:string; date:string; partner_entity?:string|null};
type Account = {code:string; name:string};
type Partner = {entity_id:string;code:string;name:string;aliases:string[]};
type PartnerCatalog = {partners:Partner[];intercompany_accounts:string[]};
type ReturnDetails = {actor:string;comment:string;at:string};
type DraftSummary = {draft_key:string; batch_id:number; revision:number; posting_month:string; description:string; modified_at:string; status?:'draft'|'rejected'; returned?:boolean; needs_correction_save?:boolean; return_details?:ReturnDetails|null; counterparty?:string|null;manual_intercompany?:boolean;line_partner_mode?:boolean};
type StoredLine = Pick<Line,'account'|'debit'|'credit'|'notes'|'date'|'partner_entity'>;
type StoredDraft = DraftSummary & {lines:StoredLine[]};
type SaveResult = {draft_key:string; batch_id:number; revision:number};
// Same projection for persistence and dirty-state detection.
const journalLines = (rows:Line[]):StoredLine[] => rows.filter(row=>row.account||row.notes.trim()||row.debit!==''||row.credit!==''||row.partner_entity)
  .map(({account,debit,credit,notes,date,partner_entity})=>({account,debit,credit,notes,date,partner_entity:partner_entity||null}));
const fingerprint = (month:string,description:string,rows:Line[],flag:boolean) => JSON.stringify([month,description,journalLines(rows),flag]);
const selectedPartners=(rows:Line[])=>[...new Set(rows.map(row=>row.partner_entity).filter((p):p is string=>!!p))];
const draftEndpoint = '/api/journal-drafts';
async function draftRequest<T>(query:URLSearchParams, payload?:unknown):Promise<T>{
  const res=await fetch(draftEndpoint+'?'+query.toString(),{method:payload===undefined?'GET':'POST',
    ...(payload!==undefined?{headers:{'Content-Type':'application/json'},body:JSON.stringify(payload)}:{}),
    cache:'no-store'});
  const data=await res.json();
  if(!res.ok)throw new Error(typeof data.error==='string'?data.error:'Draft service unavailable.');
  return data as T;
}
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
      <span className="pill">DRAFT WORKSPACE</span></div>
    <div className="warning"><strong>Draft workflow.</strong> Account selection uses approved reference data. Save the draft before posting, and save again after editing. Post directly here; transactions requiring review are held outside the ledger.</div>
    <div className="panel"><label htmlFor="journal-entity"><strong>Posting entity</strong></label>{' '}
      <select id="journal-entity" value={selected?.entity_id ?? ''} disabled={catalog.entities.length<=1}
        onChange={e=>{if(!catalog.can_edit || !selected || window.confirm('Switch entity? Unsaved worksheet changes will be discarded. Saved drafts and local copies are retained.'))setEntity(e.target.value);}}>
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
  const [drafts,setDrafts] = useState<DraftSummary[]>([]);
  const [draftAvailable,setDraftAvailable] = useState(false);
  const [listError,setListError] = useState('');
  const [busy,setBusy] = useState(false);
  const busyRef = useRef(false);
  const [current,setCurrent] = useState<SaveResult|null>(null);
  const [savedFingerprint,setSavedFingerprint] = useState<string|null>(null);
  const [returnDetails,setReturnDetails] = useState<ReturnDetails|null>(null);
  const [returnedUnsaved,setReturnedUnsaved] = useState(false);
  const pendingKey = useRef<string|null>(null);
  const [month,setMonth] = useState(()=>today().slice(0,7));
  const [description,setDescription] = useState('');
  const [manualIC,setManualIC]=useState(false);
  const [partnerCatalog,setPartnerCatalog]=useState<PartnerCatalog|null>(null);
  const [partnerError,setPartnerError]=useState('');
  useEffect(()=>{
    let active=true;
    fetch('/api/journal-workflow?'+new URLSearchParams({action:'partners',entity}),{cache:'no-store'})
      .then(async res=>{if(!res.ok)throw Error('Partner catalog unavailable');return await res.json() as PartnerCatalog;})
      .then(data=>{if(active){setPartnerCatalog(data);setPartnerError('');}})
      .catch(()=>{if(active)setPartnerError('Partner catalog unavailable. Refresh before selecting a partner.');});
    return()=>{active=false;};
  },[entity]);
  const icAccounts=useMemo(()=>new Set(partnerCatalog?.intercompany_accounts??[]),[partnerCatalog]);
  const detected=rows.some(row=>icAccounts.has(row.account));
  const hasTaggedRows=rows.some(row=>!!row.partner_entity);
  const showPartner=manualIC||detected||hasTaggedRows;
  const partnerOptions=useMemo(()=> (partnerCatalog?.partners??[]).map(p=>({code:p.entity_id,name:[p.code,p.name].join(' · '),searchTerms:[p.code,p.name,...p.aliases]})),[partnerCatalog]);
  const partnerNames=useMemo(()=>new Map((partnerCatalog?.partners??[]).map(p=>[p.entity_id,p.code+' — '+p.entity_id])),[partnerCatalog]);
  const grid = useRef<AgGridReact<Line>>(null);
  const names = useMemo(()=>new Map(accounts.map(a=>[a.code,a.name])),[accounts]);
  const editable = !readOnly && hydrated && !busy;
  const savedAndUnchanged = !returnedUnsaved && !!current && savedFingerprint!==null && savedFingerprint===fingerprint(month,description,rows,manualIC);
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
  const refreshDrafts = async()=>{
    try{
      const data=await draftRequest<{drafts:DraftSummary[]}>(new URLSearchParams({entity}));
      setDrafts(data.drafts);setDraftAvailable(true);setListError('');
    }catch(error){
      setDraftAvailable(false);setDrafts([]);
      setListError(error instanceof Error?error.message:'Persistent drafts unavailable.');
    }
  };
  useEffect(()=>{
    let active=true;
    draftRequest<{drafts:DraftSummary[]}>(new URLSearchParams({entity})).then(data=>{
      if(active){setDrafts(data.drafts);setDraftAvailable(true);setListError('');}
    }).catch(error=>{
      if(active){setDraftAvailable(false);setListError(error instanceof Error?error.message:'Persistent drafts unavailable.');}
    });
    return ()=>{active=false;};
  },[entity]);

  const startBusy=()=>{
    if(busyRef.current)return false;
    busyRef.current=true;setBusy(true);return true;
  };
  const finishBusy=()=>{busyRef.current=false;setBusy(false);};
  const emptyRows=(postingMonth:string)=>initial(entity).map(row=>({...row,date:postingMonth+'-01'}));
  const newDraft=()=>{
    if(!editable||!window.confirm('Start a new worksheet? Unsaved changes will be discarded; saved drafts and local copies will remain.'))return;
    grid.current?.api.stopEditing(true);
    setCurrent(null);setSavedFingerprint(null);setReturnDetails(null);setReturnedUnsaved(false);pendingKey.current=null;setDescription('');setManualIC(false);setRows(emptyRows(month));setMessage('New unsaved draft.');
  };
  const loadDraft=async(key:string)=>{
    if(!draftAvailable||busyRef.current||!window.confirm('Open saved draft? Unsaved worksheet changes will be discarded.'))return;
    if(!startBusy())return;
    try{
      grid.current?.api.stopEditing(true);
      const data=await draftRequest<{drafts:StoredDraft[]}>(new URLSearchParams({entity,draft_key:key}));
      const item=data.drafts[0];
      if(!item)throw new Error('Draft not found.');
      const restored:Line[]=item.lines.map((line,i)=>({...line,id:i+1,subsidiary:entity}));
      const padded=[...restored,...Array.from({length:Math.max(0,25-restored.length)},(_,i)=>({...blank(restored.length+i+1,entity),date:item.posting_month+'-01'}))];
      if(!validDraft(padded,entity))throw new Error('Saved draft has an unsupported worksheet format.');
      setMonth(item.posting_month);setDescription(item.description);setManualIC(!!item.manual_intercompany||(!item.line_partner_mode&&!!item.counterparty));setRows(padded);
      setReturnDetails(item.returned?item.return_details??null:null);setReturnedUnsaved(!!item.needs_correction_save);
      setCurrent({draft_key:item.draft_key,batch_id:item.batch_id,revision:item.revision});setSavedFingerprint(item.needs_correction_save||!item.line_partner_mode?null:fingerprint(item.posting_month,item.description,padded,!!item.manual_intercompany));pendingKey.current=item.draft_key;
      setMessage(item.needs_correction_save?'Returned for correction. Review the explanation, correct and save the draft before resubmitting.':!item.line_partner_mode&&item.counterparty?'Legacy draft: previous partner '+item.counterparty+'. Select applicable lines and save before posting.':'Saved draft opened. Save any changes before posting.');
    }catch(error){setMessage(error instanceof Error?error.message:'Unable to load draft.');}
    finally{finishBusy();}
  };
  const savePersistent=async()=>{
    if(!editable||!draftAvailable||!grid.current||busyRef.current)return;
    grid.current.api.stopEditing();
    const all:Line[]=[];
    grid.current.api.forEachNode(node=>{if(node.data)all.push({...node.data});});
    if(!validDraft(all,entity)){setMessage('Worksheet data is invalid.');return;}
    const lines=journalLines(all);
    const partners=selectedPartners(all);
    if(partners.length>1){setMessage('Use a separate journal for each different partner. Ordinary lines may be left blank.');return;}
    if(!/^[0-9]{4}-(?:0[1-9]|1[0-2])$/.test(month)||month.startsWith('0000')){
      setMessage('Select a valid posting month.');return;
    }
    for(const [index,line] of lines.entries()){
      const d=minor(line.debit),c=minor(line.credit);
      if(d===null||c===null||(d>0&&c>0)){setMessage('Line '+(index+1)+': check debit and credit amounts.');return;}
      if(line.account&&!names.has(line.account)){setMessage('Line '+(index+1)+': select an available account or leave it blank for now.');return;}
      if(!line.date.startsWith(month+'-')){setMessage('Line '+(index+1)+': date must be within posting month.');return;}
    }
    if(!startBusy())return;
    try{
      const key=current?.draft_key??pendingKey.current??crypto.randomUUID();
      pendingKey.current=key;
      const saved=await draftRequest<SaveResult>(new URLSearchParams({action:'save'}),
        {draft_key:key,entity,expected_revision:current?.revision??0,posting_month:month,description,lines,manual_intercompany:manualIC,line_partner_mode:true});
      setCurrent(saved);setRows(all);setSavedFingerprint(fingerprint(month,description,all,manualIC));setReturnedUnsaved(false);
      setMessage('Draft #'+saved.batch_id+' saved to database · revision '+saved.revision+' · Ready to request posting.');
      await refreshDrafts();
    }catch(error){setMessage((error instanceof Error?error.message:'Save failed.')+' Check saved drafts before retrying an uncertain save.');await refreshDrafts();}
    finally{finishBusy();}
  };
  const postPersistent=async()=>{
    if(!editable||!draftAvailable||!grid.current||!current||returnedUnsaved||busyRef.current)return;
    // Check actual committed editor data, not just React's last render.
    grid.current.api.stopEditing();
    const all:Line[]=[];
    grid.current.api.forEachNode(node=>{if(node.data)all.push({...node.data});});
    if(!validDraft(all,entity)||savedFingerprint===null||fingerprint(month,description,all,manualIC)!==savedFingerprint){
      setRows(all);setMessage('Save your changes before posting.');return;
    }
    const partner=selectedPartners(all)[0]??'';
    if(partner&&(!/^(?:992580|5090(?:0[1-9]|[1-4][0-9]|50))$/.test(partner)||partner===entity)){
      setMessage('Enter a valid different counterparty entity or leave blank.');return;
    }
    if(!window.confirm('Request posting of saved draft #'+current.batch_id+'? Valid entries post immediately; exceptions are held for independent review.'))return;
    if(!startBusy())return;
    try{
      // No implicit save: the backend receives the existing saved revision.
      const response=await fetch('/api/journal-workflow',{method:'POST',headers:{'Content-Type':'application/json'},cache:'no-store',
        body:JSON.stringify({entity,draft_key:current.draft_key,expected_revision:current.revision,action:'request_post',counterparty:partner||null,comment:''})});
      const result=await response.json();
      if(!response.ok)throw new Error(result.error||'Posting request failed.');
      if(!['posted','pending_review'].includes(result.status))throw new Error('Unexpected posting status; verify batch before retrying.');
      setCurrent(null);setSavedFingerprint(null);setReturnDetails(null);setReturnedUnsaved(false);pendingKey.current=null;setRows(emptyRows(month));setDescription('');setManualIC(false);
      setMessage('Batch #'+result.batch_id+(result.status==='posted'?' successfully posted to the ledger.':' submitted to the Review Center — not posted. Reason: '+String(result.review_reason||'review required').replaceAll('_',' ')+'.'));
      window.dispatchEvent(new Event('oneledger:review-changed'));await refreshDrafts();
    }catch(error){setMessage((error instanceof Error?error.message:'Request failed.')+' Check saved drafts and Review Center before retrying an uncertain request.');await refreshDrafts();}
    finally{finishBusy();}
  };
  const discardPersistent=async()=>{
    if(!editable||!current||returnedUnsaved||!draftAvailable||busyRef.current||
       !window.confirm('Discard this saved draft? Its audit history will be retained.'))return;
    if(!startBusy())return;
    try{
      await draftRequest<SaveResult>(new URLSearchParams({action:'discard'}),
        {draft_key:current.draft_key,entity,expected_revision:current.revision});
      setCurrent(null);setSavedFingerprint(null);setReturnDetails(null);setReturnedUnsaved(false);pendingKey.current=null;setRows(emptyRows(month));setDescription('');setManualIC(false);
      setMessage('Saved draft discarded. Audit history retained.');await refreshDrafts();
    }catch(error){setMessage(error instanceof Error?error.message:'Discard failed.');}
    finally{finishBusy();}
  };
  const onCellValueChanged = (event:CellValueChangedEvent<Line>)=>{
    if(!editable || !event.data)return;
    const updated={...event.data};
    setRows(old=>old.map(row=>row.id===updated.id?updated:row));
    setMessage('Unsaved changes');
  };
  const cols = useMemo<ColDef<Line>[]>(()=>[
    {field:'subsidiary',headerName:'Subsidiary ID',minWidth:135,width:155,editable:false},
    ...(showPartner?[{colId:'partner',headerName:'Vendor / Partner',minWidth:175,width:210,cellDataType:false,
      editable:editable&&!!partnerCatalog,cellEditor:AccountEditor,cellEditorPopup:true,cellEditorPopupPosition:'under' as const,cellEditorParams:{accounts:partnerOptions},
      field:'partner_entity',valueSetter:p=>{if(!p.data)return false;p.data.partner_entity=String(p.newValue??'')||null;return true;},
      valueFormatter:p=>partnerNames.get(String(p.value??''))??String(p.value??''),tooltipValueGetter:()=> 'Select a partner only on applicable lines. Leave ordinary lines blank.'} satisfies ColDef<Line>]:[]),
    {field:'account',headerName:'Account',minWidth:240,width:270,cellDataType:false,cellEditor:AccountEditor,
      cellEditorPopup:true,cellEditorPopupPosition:'under',cellEditorParams:{accounts},
      valueFormatter:p=>p.value ? (names.has(String(p.value))?String(p.value)+' - '+names.get(String(p.value)):String(p.value)+' - Account unavailable'):'',
      tooltipValueGetter:p=>names.get(String(p.value??''))??'Search by account code or description'},
    {headerName:'Description',minWidth:245,flex:2,editable:false,cellClass:'readonly-cell',
      valueGetter:p=>p.data?.account ? names.get(p.data.account)??'Account unavailable' : ''},
    {field:'debit',headerName:'Debit',minWidth:125,width:145,type:'numericColumn',cellDataType:false,
      valueParser:p=>String(p.newValue??'')},
    {field:'credit',headerName:'Credit',minWidth:125,width:145,type:'numericColumn',cellDataType:false,
      valueParser:p=>String(p.newValue??'')},
    {field:'notes',headerName:'Notes',minWidth:195,flex:2,cellDataType:false},
    {field:'date',headerName:'Date',minWidth:125,width:145,cellDataType:false},
  ],[accounts,names,showPartner,editable,partnerCatalog,partnerOptions,partnerNames]);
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
      return [...old,...Array.from({length:Math.min(25,1000-max)},(_,i)=>({...blank(max+i+1,entity),date:month+'-01'}))];
    });
  };
  const saveLocalCopy=()=>{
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
  const clearLocalCopy=()=>{
    if(!editable||!window.confirm('Clear this entity’s local worksheet and saved draft?'))return;
    try{window.localStorage.removeItem(storageKey);setRows(initial(entity));setMessage('Local worksheet cleared.');}
    catch{setMessage('Could not remove the saved draft.');}
  };
  return <><div className="panel">
    <div className="table-header"><div><strong>Saved drafts — {entity}</strong>
      <p>Open a saved or returned journal. Returned entries need correction and fresh independent review. Drafts do not affect the ledger.</p></div>
      <button className="btn" disabled={busy} onClick={()=>{void refreshDrafts();}}>Refresh</button></div>
    {listError&&<p className="warning" role="status">{listError} Local copies remain available.</p>}
    {draftAvailable&&drafts.length===0&&<p className="muted">No saved drafts for this entity.</p>}
    {draftAvailable&&drafts.length>0&&<div className="table-scroll"><table className="ledger-table">
      <thead><tr><th>Batch</th><th>Posting month</th><th>Description</th><th>Status</th><th>Review feedback</th><th>Revision</th><th>Action</th></tr></thead>
      <tbody>{drafts.map(d=><tr key={d.draft_key}><td>#{d.batch_id}</td><td>{d.posting_month}</td>
      <td>{d.description||'Untitled draft'}</td><td>{d.returned?(d.needs_correction_save?'Returned for Correction':'Returned — saved for resubmission'):'Saved Draft'}</td><td style={{whiteSpace:'pre-wrap',overflowWrap:'anywhere'}}>{d.return_details?d.return_details.actor+': '+d.return_details.comment:'—'}</td><td>{d.revision}</td><td><button className="btn" disabled={busy||!hydrated}
        onClick={()=>{void loadDraft(d.draft_key);}}>{d.returned?'Correct / Open':'Open'}</button></td></tr>)}</tbody>
    </table></div>}
    </div>
    <div className="panel journal"><div className="table-header"><div><strong>{current?'Draft #'+current.batch_id+' · revision '+current.revision:'New journal worksheet'} — {entity}</strong>
    <p>{readOnly?'Read-only worksheet or no active accounts.':'Search accounts by code or description. Use arrow keys, Enter or Tab to select. Add rows as needed.'}</p></div>
    <span className="environment">{!hydrated?'LOADING':returnedUnsaved?'RETURNED FOR CORRECTION':savedAndUnchanged?'SAVED DRAFT':current?'UNSAVED CHANGES':'UNSAVED DRAFT'}</span></div>
    {returnDetails&&<div className="warning"><strong>Returned for correction</strong><p style={{whiteSpace:'pre-wrap',overflowWrap:'anywhere'}}>{returnDetails.comment}</p><p className="muted">{returnDetails.actor} · {returnDetails.at}</p><p>Save corrections, then request posting again for independent review.</p></div>}
    <div className="journal-actions"><label>Posting month <input type="month" value={month} disabled={!editable} onChange={e=>setMonth(e.target.value)}/></label>
      <label>Description <input value={description} maxLength={500} disabled={!editable} onChange={e=>setDescription(e.target.value)}/></label>
      <label><input type="checkbox" checked={showPartner} disabled={!editable||detected||hasTaggedRows} onChange={e=>setManualIC(e.target.checked)}/> Intercompany transaction</label></div>
    {partnerError&&<p className="warning">{partnerError}</p>}
    {showPartner&&<p className="muted">{detected?'Intercompany account detected. ':''}Search by vendor code or subsidiary ID in the Vendor / Partner column. Select only applicable lines; ordinary lines stay blank. Use separate journals for different partners.</p>}
    <div className="grid-wrap"><AgGridReact<Line> ref={grid} theme={gridTheme} rowData={rows} columnDefs={cols}
      getRowId={p=>String(p.data.id)} defaultColDef={{editable,resizable:true,sortable:false}}
      rowHeight={38} headerHeight={42} singleClickEdit stopEditingWhenCellsLoseFocus onCellValueChanged={onCellValueChanged}/></div>
    <div className="totals">{totals.valid?<><span>Debit Total <strong>{currency(totals.debit)}</strong></span>
      <span>Credit Total <strong>{currency(totals.credit)}</strong></span><span className={totals.debit===totals.credit?'balanced':'unbalanced'}>Difference <strong>{currency(totals.debit-totals.credit)}</strong></span></>:<span className="unbalanced">Invalid amount or total exceeds limit.</span>}</div>
    <div className="journal-actions"><button disabled={!editable||rows.length>=1000} className="btn" onClick={add}><CirclePlus size={17}/> Add 25 Rows</button>
      <button disabled={!editable} className="btn" onClick={newDraft}>New Draft</button>
      <button disabled={!editable||!current||returnedUnsaved||!draftAvailable} className="btn danger" onClick={()=>{void discardPersistent();}}><Trash2 size={16}/> Discard Saved Draft</button>
      <button disabled={!editable||!!current||showPartner} className="btn" onClick={saveLocalCopy}>Save Local Copy</button>
      <button disabled={!editable||!!current} className="btn" onClick={clearLocalCopy}>Clear Local Copy</button><span className="grow"/>
      <button disabled={!editable||!draftAvailable} className="btn" onClick={()=>{void savePersistent();}}><Save size={16}/> Save Draft</button>
      <button disabled={!editable||!draftAvailable||!savedAndUnchanged} className="btn primary" onClick={()=>{void postPersistent();}}>{busy?'Working…':'Post Journal Entry'}</button></div>
    {!readOnly&&!savedAndUnchanged&&<p className="muted">Save the current worksheet as a database draft before posting.</p>}
    {message&&<p className="feedback" role="status">{message}</p>}
    </div></>;
}
