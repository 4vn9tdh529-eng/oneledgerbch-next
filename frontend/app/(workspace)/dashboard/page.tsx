import Link from 'next/link';
import {Landmark,BookOpen,FileSpreadsheet,FileText,ClipboardCheck,ArrowLeftRight,Building2,ShieldCheck} from 'lucide-react';
import {workspaceUser} from '../../../lib/permissions';
import {readAccounting,type JournalCatalog} from '../../../lib/accounting';

export default async function Dashboard(){
 const user=await workspaceUser();
 if(!user)return <p className="warning">Connect the accounting service and sign in to view your workspace.</p>;
 const catalog=await readAccounting<JournalCatalog>('/api/v1/accounting/journal-catalog');
 const corporate=user.role==='admin'||user.entities.includes('992580');
 const writer=user.role!=='viewer';
 const first=catalog?.entities.length===1?catalog.entities[0]:undefined;
 const entityQuery=first?'?entity='+encodeURIComponent(first.entity_id):'';
 const cards=[
  {href:'/financial-manager/trial-balance'+entityQuery,title:'Trial Balance',Icon:Landmark,description:'Review posted account balances and drill into supporting ledger activity.'},
  {href:'/financial-manager/general-ledger'+entityQuery,title:'General Ledger',Icon:BookOpen,description:'Trace posted records to their original journal or imported source.'},
  {href:'/financial-manager/financial-statements'+entityQuery,title:'Financial Statements',Icon:FileText,description:'Generate period reports and download Excel workbooks.'},
  {href:writer?'/journal-entries/new':'/journal-entries/lookup',title:writer?'New Journal Entry':'Journal History',Icon:FileSpreadsheet,description:writer?'Create a persistent journal draft and request posting.':'Look up authorized journal and import batches.'},
  {href:'/review-center',title:'Review Center',Icon:ClipboardCheck,description:writer?'Review accounting exceptions, decisions and posting status.':'Read accessible journal and import review history.'},
  ...(writer?[{href:'/csv-import',title:'CSV Import Manager',Icon:FileSpreadsheet,description:'Validate ERP transaction files and manage import exceptions.'}]:[]),
  ...(corporate?[{href:'/financial-manager/intercompany-reconciliation',title:'Intercompany Reconciliation',Icon:ArrowLeftRight,description:'Review reciprocal balances and supporting evidence.'},{href:'/financial-manager/eliminations',title:'Elimination Journal',Icon:ClipboardCheck,description:'Inspect separately maintained group adjustment proposals and approvals.'},{href:'/chart-of-accounts',title:'Corporate Chart of Accounts',Icon:BookOpen,description:'View standardized corporate accounts.'}]:[]),
  ...(user.role==='admin'?[{href:'/subsidiaries',title:'Subsidiary Registry',Icon:Building2,description:'Inspect registered posting entities and ERP tiers.'},{href:'/erp-mapping',title:'ERP Mapping',Icon:ArrowLeftRight,description:'Maintain and approve account mappings.'},{href:'/administration',title:'Administration',Icon:ShieldCheck,description:'Manage employee access and entity grants.'}]:[])
 ];
 return <>
 <div className="heading-line"><div><div className="eyebrow">FINANCE OVERVIEW</div><h1>Accounting Dashboard</h1><p className="muted">Bulldog Consolidated Holdings · Welcome, {user.username}</p></div>{writer&&<Link className="btn primary" href="/journal-entries/new">New Journal Entry</Link>}</div>
 {!catalog&&<p className="warning" role="alert">The entity catalog is unavailable. No entity count or financial balances are assumed.</p>}
 <div className="metrics"><div className="metric"><span>Access role</span><strong>{user.role==='admin'?'Administrator':user.role==='accountant'?'Accountant':'Viewer'}</strong><small>{writer?'Authorized accounting actions':'Read-only access'}</small></div><div className="metric"><span>Posting entities accessible</span><strong>{catalog?catalog.entities.length:'Unavailable'}</strong><small>{first?first.entity_id+' — '+first.name:corporate?'Corporate reporting scope':'Assigned entities only'}</small></div><div className="metric"><span>Reporting scope</span><strong>{corporate?'Corporate':'Entity'}</strong><small>{corporate?'Group worksheets remain provisional':'Restricted to authorized posting entities'}</small></div></div>
 <h2>Accounting workspace</h2><div className="card-grid">{cards.map(({href,title,Icon,description})=><Link className="feature-card" href={href} key={href}><Icon/><strong>{title}</strong><p>{description}</p><span>Open workspace →</span></Link>)}</div>
 <p className="muted" style={{marginTop:20}}>Reports use posted history from the connected accounting service. No illustrative financial balances are displayed here. Group adjustments are not certified consolidated statements.</p>
 </>;
}
