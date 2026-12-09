import Link from 'next/link';
import {readAccounting} from '../../../../../lib/accounting';
import {money,ledgerUrl} from '../../../../../lib/ledger-report';
type Query={entity?:string;start?:string;end?:string;section?:string;account?:string;side?:string;offset?:string;size?:string};
type Detail={entity:string;start:string;end:string;section:string;account:string;side:string;integrity_errors:number;total:number;debit:string;credit:string;rows:{entity_id?:string;record_id:number;transaction_id:string;period:string;code:string|null;name:string;debit:string;credit:string;date:string;notes:string|null;batch_origin:string|null;batch_number:number|null}[]};
const validMonth=/^[0-9]{4}-(0[1-9]|1[0-2])$/;
export default async function StatementDetail({searchParams}:{searchParams:Promise<Query>}){
 const q=await searchParams;
 const entity=q.entity??'',start=q.start??'',end=q.end??'',section=q.section??'',account=q.account??'',side=q.side??'net';
 const size=Number(q.size??'10'),offset=Number(q.offset??'0');
 if(Object.values(q).some(v=>typeof v!=='string')||!/^(?:992580|509000|5090(?:0[1-9]|[1-4][0-9]|50))$/.test(entity)||!validMonth.test(start)||!validMonth.test(end)||start>end||start.startsWith('0000')||end.startsWith('0000')||!section||section.length>40||!account||account.length>136||!['net','debit','credit'].includes(side)||!Number.isSafeInteger(offset)||offset<0||offset>10000000||!Number.isSafeInteger(size)||size<10||size>100||size%10!==0)return <p className="warning">Invalid statement detail filters.</p>;
 const base={entity,start,end,section,account,side};
 const report=await readAccounting<Detail>(`/api/v1/accounting/financial-statement-detail?${new URLSearchParams({...base,offset:String(offset),limit:String(size)})}`);
 const href=(n:number)=>'/financial-manager/general-ledger/statement-detail?'+new URLSearchParams({...base,offset:String(n),size:String(size)});
 return <><div className="heading-line"><div><div className="eyebrow">FINANCIAL MANAGER / GENERAL LEDGER / STATEMENT DETAIL</div><h1>Statement Account Detail</h1><p className="muted">{entity} · {start} to {end} · {section.replaceAll('_',' ')}</p></div><Link className="btn" href="/financial-manager/financial-statements">Financial Statements</Link></div>
 {!report?<p className="warning">Supporting ledger records unavailable.</p>:report.integrity_errors>0?<p className="warning">Ledger integrity issues prevent displaying this detail.</p>:<section className="panel">
 <div className="totals"><span>Debit <strong>{money(report.debit)}</strong></span><span>Credit <strong>{money(report.credit)}</strong></span><span>Records <strong>{report.total}</strong></span></div>
 <p className="muted">Exact supporting posted records; account and classification match the statement. Debits and credits are shown in ledger convention.</p>
 <div className="table-scroll"><table className="ledger-table"><thead><tr>{entity==='509000'&&<th>Posting entity</th>}<th>Period</th><th>Date</th><th>Account</th><th>Transaction ID</th><th>Batch #</th><th>Notes</th><th>Debit</th><th>Credit</th></tr></thead><tbody>
 {report.rows.map(r=>{const origin=entity==='509000'?r.entity_id:entity;return <tr key={r.record_id}>{entity==='509000'&&<td>{origin??'Unavailable'}</td>}<td>{origin?<Link className="amount-link" href={ledgerUrl(origin,r.period,account)}>{r.period}</Link>:r.period}</td><td>{r.date}</td><td>{r.code??'Unclassified'} — {r.name}</td><td>{r.transaction_id} · #{r.record_id}</td><td>{origin&&r.batch_number!=null&&(r.batch_origin==='journal'||r.batch_origin==='import')?<Link className="amount-link" href={'/journal-entries/lookup?'+new URLSearchParams({entity:origin,batch:String(r.batch_number),kind:r.batch_origin})}>{r.batch_number}</Link>:r.batch_number??'—'}</td><td>{r.notes??'—'}</td><td className="numeric">{money(r.debit)}</td><td className="numeric">{money(r.credit)}</td></tr>;})}
 </tbody></table></div>
 {!report.rows.length&&<p className="muted">No matching posted activity.</p>}
 <div className="journal-actions"><form action="/financial-manager/general-ledger/statement-detail">{Object.entries(base).map(([k,v])=><input key={k} type="hidden" name={k} value={v}/>)}<label>Showing <select name="size" defaultValue={size}>{Array.from({length:10},(_,i)=>(i+1)*10).map(n=><option key={n} value={n}>{n}</option>)}</select> entries per page</label> <button className="btn" type="submit">Apply</button></form><span className="grow"/>{offset>0?<Link className="btn" href={href(Math.max(0,offset-size))}>Previous</Link>:<button className="btn" style={{borderColor:'transparent',opacity:.45}} disabled>Previous</button>}{offset+size<report.total?<Link className="btn" href={href(offset+size)}>Next</Link>:<button className="btn" style={{borderColor:'transparent',opacity:.45}} disabled>Next</button>}</div>
 </section>}</>;
}
