import Link from 'next/link';
import {Landmark,BookOpen,FileSpreadsheet,FileText,ClipboardCheck,ArrowLeftRight,Building2,ShieldCheck} from 'lucide-react';
import {workspaceUser} from '../../../lib/permissions';
import {readAccounting,type JournalCatalog} from '../../../lib/accounting';
import {money} from '../../../lib/ledger-report';
import DashboardFilters from './dashboard-filters';
import PerformanceChart from './performance-chart';
import {statementHref,lookupHref,type DashboardSummary,type SearchResult,type Reconciliation,type EliminationSummary} from './dashboard-types';

type Query={entity?:string;end?:string;basis?:string};
const monthValid=(v:string)=>/^[0-9]{4}-(0[1-9]|1[0-2])$/.test(v)&&!v.startsWith('0000');
const statuses:Record<string,string>={draft:'Saved draft',posted:'Posted',pending_review:'Pending review',approved:'Approved',rejected:'Returned',blocked:'Blocked',partial:'Partially posted',dismissed:'Dismissed'};
export default async function Dashboard({searchParams}:{searchParams:Promise<Query>}){
 const user=await workspaceUser();
 if(!user)return <p className="warning">Connect the accounting service and sign in to view your workspace.</p>;
 const catalog=await readAccounting<JournalCatalog>('/api/v1/accounting/journal-catalog');
 const corporate=user.role==='admin'||user.entities.includes('992580');
 const reviewer=user.role==='admin'||(user.role==='accountant'&&corporate);
 const writer=!!catalog?.can_edit;
 const entities=(catalog?.entities??[]).map(e=>({entity_id:e.entity_id,name:e.name}));
 if(catalog&&corporate)entities.unshift({entity_id:'509000',name:'Group reporting (provisional)'});
 const q=await searchParams;
 const defaultEntity=entities[0]?.entity_id??'';
 const valid=Object.values(q).every(v=>typeof v==='string')&&(!q.entity||entities.some(e=>e.entity_id===q.entity))&&(!q.end||monthValid(q.end))&&(!q.basis||['combined','adjusted'].includes(q.basis));
 const entity=valid?(q.entity||defaultEntity):defaultEntity;
 const basis=entity==='509000'&&q.basis==='adjusted'?'adjusted':'combined';
 const selected=entities.find(e=>e.entity_id===entity);
 const summary=valid&&selected?await readAccounting<DashboardSummary>(`/api/v1/accounting/dashboard?${new URLSearchParams({entity,basis,...(q.end?{end:q.end}:{})})}`):null;
 const end=summary?.end??(valid&&q.end?q.end:new Date().toISOString().slice(0,7));
 const group=entity==='509000';
 const scoped=valid&&!!selected&&!!summary;
 const activityQuery=new URLSearchParams({period:end,limit:'10',...(group?{}:{entity})});
 const own=writer&&!corporate;
 const ownStatus=(status:string)=>readAccounting<SearchResult>(`/api/v1/accounting/journal-search?${new URLSearchParams({...Object.fromEntries(activityQuery),status,creator:user.username})}`);
 const [recent,count,pending,returned,reconciliation,eliminations]=await Promise.all([
  scoped?readAccounting<SearchResult>(`/api/v1/accounting/journal-search?${activityQuery}`):null,
  scoped&&reviewer?readAccounting<{count:number;journal_count?:number;import_count?:number}>('/api/v1/accounting/journal-workflow/count'):null,
  scoped&&own?ownStatus('pending_review'):null,
  scoped&&own?ownStatus('rejected'):null,
  scoped&&corporate&&group?readAccounting<Reconciliation>(`/api/v1/accounting/intercompany-reconciliation?${new URLSearchParams({end,limit:'1'})}`):null,
  scoped&&corporate&&group?readAccounting<EliminationSummary>(`/api/v1/accounting/eliminations?${new URLSearchParams({period:end,limit:'1'})}`):null,
 ]);
 const statement=statementHref(entity,end,basis);
 const localQuery=!group&&selected?'?'+new URLSearchParams({entity,period:end}):'';
 const groupQuery='?'+new URLSearchParams({end});
 const cards=[
  ...(selected?[{href:statement,title:'Financial Statements',Icon:FileText,description:'Generate period reports and download Excel workbooks.'}]:[]),
  ...(!group&&selected?[{href:'/financial-manager/trial-balance'+localQuery,title:'Trial Balance',Icon:Landmark,description:'Review balances and supporting ledger activity.'},{href:'/financial-manager/general-ledger'+localQuery,title:'General Ledger',Icon:BookOpen,description:'Trace posted records to journal or import sources.'}]:[]),
  ...(group&&selected?[{href:'/financial-manager/trial-balance?entity=992580&period='+end,title:'HQ Trial Balance',Icon:Landmark,description:'Open the Corporate HQ posting ledger, not a group trial balance.'},{href:'/financial-manager/general-ledger?entity=992580&period='+end,title:'HQ General Ledger',Icon:BookOpen,description:'Open Corporate HQ posted activity.'}]:[]),
  ...(writer&&catalog?.entities.length?[{href:'/journal-entries/new',title:'New Journal Entry',Icon:FileSpreadsheet,description:'Create a persistent journal draft.'},{href:'/csv-import',title:'Import CSV',Icon:FileSpreadsheet,description:'Validate and post ERP files.'}]:[]),
  ...(selected?[{href:lookupHref(entity,end),title:'Journal & Import History',Icon:BookOpen,description:'Search accessible batches for this accounting month.'},{href:'/review-center',title:'Review Center',Icon:ClipboardCheck,description:writer?'Resolve exceptions and review posting status.':'Read accessible review history.'}]:[]),
  ...(corporate?[{href:'/financial-manager/intercompany-reconciliation'+groupQuery,title:'Intercompany Reconciliation',Icon:ArrowLeftRight,description:'Review reciprocal balances and supporting evidence.'},{href:'/financial-manager/eliminations?period='+end,title:'Elimination Journal',Icon:ClipboardCheck,description:'Inspect separate group adjustments and approvals.'},{href:'/chart-of-accounts',title:'Corporate Chart of Accounts',Icon:BookOpen,description:'View standardized corporate accounts.'}]:[]),
  ...(user.role==='admin'?[{href:'/subsidiaries',title:'Subsidiary Registry',Icon:Building2,description:'Inspect posting entities and ERP tiers.'},{href:'/erp-mapping',title:'ERP Mapping',Icon:ArrowLeftRight,description:'Maintain and approve account mappings.'},{href:'/administration',title:'Administration',Icon:ShieldCheck,description:'Manage employee access and entity grants.'}]:[])
 ];
 const metrics=summary?.metrics;
 return <>
 <div className="heading-line"><div><div className="eyebrow">FINANCE OVERVIEW</div><h1>Accounting Dashboard</h1><p className="muted">Bulldog Consolidated Holdings · Welcome, {user.username} · {user.role==='viewer'?'Read-only access':user.role==='admin'?'Administrator':'Accountant'}</p></div>{writer&&catalog?.entities.length?<Link className="btn primary" href="/journal-entries/new">New Journal Entry</Link>:null}</div>
 {!catalog?<p className="warning" role="alert">The entity catalog is unavailable. No financial data is assumed.</p>:!entities.length?<p className="warning" role="alert">No posting entities are assigned to your account. Contact an administrator for access.</p>:<DashboardFilters key={[entity,end,basis].join(':')} entities={entities} entity={entity} end={end} basis={basis}/>}
 {!valid&&<p className="warning" role="alert">Invalid or unauthorized dashboard filters. Select an accessible reporting entity and valid month.</p>}
 {valid&&selected&&!summary&&<p className="warning" role="alert">Financial overview unavailable. No estimated or demo figures are shown.</p>}
 {summary&&<><div className="dashboard-section-heading"><div><h2>{selected?.name??entity} · {end}</h2><p className="muted">{summary.start} to {end} · year-to-date posted movements{group?' · '+(basis==='adjusted'?'After approved adjustments':'Before eliminations'):''} · {catalog?.entities.length??0} accessible posting entities</p></div><Link className="btn" href={statement}>Open Income Statement</Link></div>
 {summary.blocked?<p className="warning" role="alert">Financial overview withheld because the underlying statement integrity checks failed.</p>:!summary.has_history?<p className="warning">No posted history through {end}. Select another period or import authorized source records. No figures are assumed.</p>:metrics&&<>
 <div className="dashboard-metrics">{[{label:'Revenue',value:metrics.revenue,href:statement,note:'Year to date'},{label:'Total expenses',value:metrics.expenses,href:statement,note:'COGS, operating, other, interest and tax'},{label:'Net income',value:metrics.net_income,href:statement,note:'Posted income movement'},{label:'Cash and cash equivalents',value:metrics.cash,href:statementHref(entity,end,basis,'balance','asof'),note:'As of month end'}].map(m=><Link className="metric dashboard-metric" key={m.label} href={m.href}><span>{m.label}</span><strong>{money(m.value)}</strong><small>{m.note} · Open report →</small></Link>)}</div>
 <p className="muted">Other income: {money(metrics.other_income)} · Revenue + other income − expenses = net income.</p>
 <PerformanceChart months={summary.months} entity={entity} basis={basis}/>
 </>}
 <details className="dashboard-notes" open={summary.blocked||group||!summary.complete}><summary>{group?'Provisional group worksheet — reporting limitations':'Reporting basis and data quality'}</summary>{summary.warnings.map((w,i)=><p key={i} className="muted">{w}</p>)}</details></>}
 <h2>Quick actions</h2><div className="dashboard-actions">{cards.map(({href,title,Icon,description})=><Link className="dashboard-action" href={href} key={href}><Icon size={19}/><div><strong>{title}</strong><small>{description}</small></div><span aria-hidden="true">→</span></Link>)}</div>
 {scoped&&<div className="dashboard-workspace-grid">
 <section className="panel"><div className="table-header"><div><h2>Recent accounting activity</h2><p>{end} · {group?'All authorized posting entities':entity} · newest batch creation first</p></div><Link className="btn" href={lookupHref(entity,end)}>View history</Link></div>
 {!recent?<p className="warning">Batch history unavailable.</p>:recent.batches.length?<div className="table-scroll" tabIndex={0} role="region" aria-label="Recent accounting batches"><table className="ledger-table"><thead><tr><th>Batch</th><th>Entity</th><th>Description</th><th>Status</th></tr></thead><tbody>{recent.batches.map(b=><tr key={b.kind+':'+b.entity+':'+b.batch_id}><td><Link className="amount-link" href={'/journal-entries/lookup?'+new URLSearchParams({entity:b.entity,batch:String(b.batch_id),kind:b.kind})}>{b.kind==='journal'?'Journal':'Import'} #{b.batch_id}</Link></td><td>{b.entity}</td><td className="dashboard-description">{b.description??'—'}</td><td>{statuses[b.status]??b.status}</td></tr>)}</tbody></table></div>:<p className="muted">No accessible batches for this accounting month.</p>}
 {recent&&<p className="muted">Showing {recent.batches.length} of {recent.total} accessible batches. Group adjustments have their own journal.</p>}</section>
 <section className="panel"><div className="table-header"><div><h2>Action center</h2><p>Review and posting controls</p></div><Link className="btn" href="/review-center">Review Center</Link></div>
 {reviewer?<div className="dashboard-queue"><Link href="/review-center"><strong>{count?.count??'Unavailable'}</strong><span>Journal / import batches requiring your attention</span><small>All authorized entities and periods, not filtered</small></Link>{count?.journal_count!==undefined&&<Link href="/review-center?view=journals"><strong>{count.journal_count}</strong><span>Manual journals</span></Link>}{count?.import_count!==undefined&&<Link href="/review-center?view=imports"><strong>{count.import_count}</strong><span>CSV imports</span></Link>}</div>:own?<div className="dashboard-queue"><Link href={lookupHref(entity,end,'pending_review',user.username)}><strong>{pending?.total??'Unavailable'}</strong><span>Your pending-review batches</span></Link><Link href={lookupHref(entity,end,'rejected',user.username)}><strong>{returned?.total??'Unavailable'}</strong><span>Your returned batches</span></Link><p className="muted">Selected month · batch-level statuses only. Partially posted imports may contain additional exceptions.</p></div>:<p className="muted">Read-only access. Inspect the status of accessible posted batches and reports.</p>}
 {group&&corporate&&<div className="dashboard-queue"><h3>Group close indicators · {end}</h3><Link href={'/financial-manager/intercompany-reconciliation?end='+end}><strong>{reconciliation&&!reconciliation.integrity_errors?reconciliation.pairs.filter(p=>['difference','missing_side','abnormal_sign'].includes(p.status)).length:'Unavailable'}</strong><span>Original reciprocal balance discrepancies</span></Link><Link href={'/financial-manager/intercompany-reconciliation?end='+end+'&pair=exceptions'}><strong>{reconciliation&&!reconciliation.integrity_errors?reconciliation.exception_count:'Unavailable'}</strong><span>Related activity exceptions</span></Link><Link href={'/financial-manager/eliminations?period='+end}><strong>{eliminations?.pending??'Unavailable'}</strong><span>Pending elimination proposals in this month</span></Link><Link href={'/financial-manager/eliminations?period='+end}><strong>{eliminations?eliminations.locked?'Locked':'Open':'Unavailable'}</strong><span>Group adjustment period</span></Link><p className="muted">Indicators are not a close certification or completion percentage.</p></div>}
 </section></div>}
 <p className="muted" style={{marginTop:20}}>Financial metrics share a read-only snapshot. Activity and review panels are separate current reads. Reload for updated records. Group reporting is provisional and does not establish completed consolidation.</p>
 </>;
}
