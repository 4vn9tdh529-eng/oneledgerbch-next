import Link from 'next/link';
import {notFound} from 'next/navigation';
import {workspaceUser} from '../../../../lib/permissions';
import {readAccounting,type CorporateAccount} from '../../../../lib/accounting';
import EliminationClient,{type Workspace} from './elimination-client';
type Query={period?:string;offset?:string;entry_id?:string};
export default async function EliminationsPage({searchParams}:{searchParams:Promise<Query>}){
 const user=await workspaceUser();
 if(!user||(user.role!=='admin'&&!user.entities.includes('992580')))notFound();
 const q=await searchParams;
 const period=q.period??new Date().toISOString().slice(0,7),offset=Number(q.offset??'0'),entry_id=q.entry_id;
 const valid=Object.values(q).every(v=>typeof v==='string')&&/^[0-9]{4}-(0[1-9]|1[0-2])$/.test(period)&&!period.startsWith('0000')&&(!entry_id||/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(entry_id))&&Number.isSafeInteger(offset)&&offset>=0&&offset<=10000000;
 const canWrite=user.role!=='viewer';
 const report=valid?await readAccounting<Workspace>(`/api/v1/accounting/eliminations?${new URLSearchParams({period,offset:String(offset),limit:'25',...(entry_id?{entry_id}:{})})}`):null;
 const accounts=canWrite&&report?await readAccounting<CorporateAccount[]>('/api/v1/accounting/corporate-accounts'):null;
 const href=(n:number)=>'/financial-manager/eliminations?'+new URLSearchParams({period,offset:String(n),...(entry_id?{entry_id}:{})});
 return <>
 <div className="heading-line"><div><div className="eyebrow">FINANCIAL MANAGER / CONSOLIDATION</div><h1>Elimination Journal</h1><p className="muted">Separate group reporting ledger · 509000 · independently reviewed adjustments</p></div><div className="journal-actions"><Link className="btn" href={'/financial-manager/intercompany-reconciliation?end='+encodeURIComponent(period)}>Reconciliation</Link><Link className="btn" href="/financial-manager/financial-statements">Financial Statements</Link></div></div>
 <section className="panel"><form className="accounting-controls" action="/financial-manager/eliminations"><label>Adjustment month <input name="period" type="month" required defaultValue={valid?period:undefined}/></label><button className="btn primary" type="submit">Submit</button></form>
 <p className="warning">Only approved entries affect the adjusted group worksheet. Legal entity books remain unchanged. Ownership, investment, noncontrolling interest and other consolidation assumptions require supporting evidence. Cash-account adjustments are not supported.</p></section>
 {!valid?<p className="warning">Invalid adjustment period or page.</p>:!report?<p className="warning">Elimination workspace unavailable.</p>:<>{entry_id&&<p><Link className="amount-link" href={'/financial-manager/eliminations?period='+encodeURIComponent(period)}>Show all adjustments for this month</Link></p>}<EliminationClient key={period+':'+offset+':'+(entry_id??'')} report={report} username={user.username} canWrite={canWrite} accounts={accounts??[]}/>
 <div className="journal-actions">{offset>0&&<Link className="btn" href={href(Math.max(0,offset-25))}>Previous</Link>}{offset+25<report.total&&<Link className="btn" href={href(offset+25)}>Next</Link>}</div></>}
 </>;
}
