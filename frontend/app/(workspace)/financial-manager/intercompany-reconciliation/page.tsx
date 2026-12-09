import Link from 'next/link';
import {notFound} from 'next/navigation';
import {workspaceUser} from '../../../../lib/permissions';
import {readAccounting} from '../../../../lib/accounting';
import {money} from '../../../../lib/ledger-report';

type Pair={approved_matches?:number;pending_matches?:number;remaining_receivable?:string;remaining_payable?:string;unmatched_lines?:number;pair_key:string;creditor:string;debtor:string;receivable:string;payable:string;difference:string;receivable_lines:number;payable_lines:number;status:string};
type Evidence={match_status?:string;elimination_id?:string|null;elimination_period?:string|null;record_id:number;entity_id:string;partner:string|null;kind:string;exception:string|null;period:string;date:string;transaction_id:string;code:string;name:string;debit:string;credit:string;notes:string|null;batch_origin:string|null;batch_number:number|null};
type Report={adjustments_enabled?:boolean;approved_matches?:number;pending_matches?:number;unmatched_lines?:number;end:string;integrity_errors:number;inferred_rows:number;related_rows:number;exception_count:number;pairs:Pair[];selected_pair:string|null;detail_count:number;rows:Evidence[]};
type Query={end?:string;pair?:string;offset?:string};
const statuses:Record<string,string>={balanced_candidate:'Balance agrees — candidate only',zero_net_activity:'Zero net activity — review evidence',missing_side:'Missing reciprocal side',difference:'Difference',abnormal_sign:'Abnormal balance sign'};
const validPair=/^(?:exceptions|(?:992580|5090(?:0[1-9]|[1-4][0-9]|50)):(?:992580|5090(?:0[1-9]|[1-4][0-9]|50)))$/;
export default async function IntercompanyPage({searchParams}:{searchParams:Promise<Query>}){
 const user=await workspaceUser();
 if(!user||(user.role!=='admin'&&!user.entities.includes('992580')))notFound();
 const q=await searchParams;
 const end=q.end??new Date().toISOString().slice(0,7),pair=q.pair,offset=Number(q.offset??'0'),limit=25;
 const valid=Object.values(q).every(v=>typeof v==='string')&&/^[0-9]{4}-(0[1-9]|1[0-2])$/.test(end)&&!end.startsWith('0000')&&
 (!pair||(validPair.test(pair)&&(!pair.includes(':')||pair.split(':')[0]!==pair.split(':')[1])))&&Number.isSafeInteger(offset)&&offset>=0&&offset<=10000000;
 const report=valid?await readAccounting<Report>(`/api/v1/accounting/intercompany-reconciliation?${new URLSearchParams({end,offset:String(offset),limit:String(limit),...(pair?{pair}:{})})}`):null;
 const href=(selected?:string,n=0)=>'/financial-manager/intercompany-reconciliation?'+new URLSearchParams({end,...(selected?{pair:selected,offset:String(n)}:{})});
 return <>
 <div className="heading-line"><div><div className="eyebrow">FINANCIAL MANAGER / INTERCOMPANY</div><h1>Intercompany Reconciliation</h1><p className="muted">Reciprocal due-from and due-to balances from posted corporate accounts.</p></div><div className="journal-actions"><Link className="btn" href={"/financial-manager/eliminations?period="+encodeURIComponent(end)}>Eliminations</Link><Link className="btn" href="/financial-manager/financial-statements">Financial Statements</Link></div></div>
 <section className="panel"><form action="/financial-manager/intercompany-reconciliation" className="accounting-controls"><label>As of month end <input type="month" name="end" defaultValue={valid?end:undefined} required/></label><button className="btn primary" type="submit">Submit</button></form>
 <p className="warning">Original legal-entity balances remain unchanged. Equal balances are candidates, not confirmed matches. When the elimination ledger is enabled, remaining balances reflect only approved reciprocal matches through the selected month. Other intercompany activity requires separate review.</p>
 {!valid?<p className="warning">Invalid reconciliation filters.</p>:!report?<p className="warning">Reconciliation unavailable.</p>:report.integrity_errors>0?<p className="warning">Reconciliation withheld: invalid related ledger history.</p>:<>
 <div className="totals"><span>Reciprocal balances <strong>{report.pairs.length}</strong></span><span>Related lines <strong>{report.related_rows}</strong></span><span>Exceptions <strong>{report.exception_count}</strong></span>{report.adjustments_enabled&&<><span>Approved matches <strong>{report.approved_matches}</strong></span><span>Pending matches <strong>{report.pending_matches}</strong></span><span>Unmatched related lines <strong>{report.unmatched_lines}</strong></span></>}</div>
 {report.inferred_rows>0&&<p className="warning">{report.inferred_rows} related lines use inferred posting periods.</p>}
 <p><Link className="amount-link" href={href('exceptions')}>Review other activity and missing or invalid counterparties ({report.exception_count})</Link></p>
 <div className="table-scroll"><table className="ledger-table"><thead><tr><th>Creditor</th><th>Debtor</th><th>Due from</th><th>Due to</th><th>Difference</th>{report.adjustments_enabled&&<><th>Remaining due from</th><th>Remaining due to</th><th>Unmatched lines</th></>}<th>Status</th><th>Evidence</th></tr></thead><tbody>
 {report.pairs.map(p=><tr key={p.pair_key}><td>{p.creditor}</td><td>{p.debtor}</td><td className="numeric">{money(p.receivable)}</td><td className="numeric">{money(p.payable)}</td><td className="numeric">{money(p.difference)}</td>{report.adjustments_enabled&&<><td className="numeric">{money(p.remaining_receivable??'0')}</td><td className="numeric">{money(p.remaining_payable??'0')}</td><td>{p.unmatched_lines}</td></>}<td>{statuses[p.status]??p.status}{report.adjustments_enabled&&<p className="muted">{p.approved_matches??0} approved · {p.pending_matches??0} pending</p>}</td><td><Link className="amount-link" href={href(p.pair_key)}>{p.receivable_lines+p.payable_lines} lines</Link></td></tr>)}
 </tbody></table></div>{!report.pairs.length&&<p className="muted">No reciprocal due-from/due-to activity through this month.</p>}
 </>}</section>
 {valid&&report&&!report.integrity_errors&&pair&&<section className="panel"><div className="table-header"><div><h2>{pair==='exceptions'?'Exception evidence':'Reciprocal evidence: '+pair}</h2><p>{report.detail_count} posted lines through {end}. Source identifiers are evidence, not proof of matching.</p></div><Link className="btn" href={href()}>Close detail</Link></div>
 <div className="table-scroll"><table className="ledger-table"><thead><tr><th>Posting entity</th><th>Partner</th><th>Period / date</th><th>Account</th><th>Transaction</th><th>Batch</th><th>Notes / exception</th>{report.adjustments_enabled&&<th>Match status</th>}<th>Debit</th><th>Credit</th></tr></thead><tbody>
 {report.rows.map(row=><tr key={row.record_id}><td>{row.entity_id}</td><td>{row.partner??'Missing'}</td><td>{row.period} / {row.date}</td><td>{row.code} — {row.name}</td><td>{row.transaction_id} · #{row.record_id}</td><td>{row.batch_number!==null&&(row.batch_origin==='import'||row.batch_origin==='journal')?<Link className="amount-link" href={'/journal-entries/lookup?'+new URLSearchParams({entity:row.entity_id,batch:String(row.batch_number),kind:row.batch_origin})}>{row.batch_number}</Link>:row.batch_number??'—'}</td><td>{row.exception?.replaceAll('_',' ')??row.kind}{row.notes?' · '+row.notes:''}</td>{report.adjustments_enabled&&<td>{row.elimination_id&&row.elimination_period?<Link className="amount-link" href={'/financial-manager/eliminations?'+new URLSearchParams({period:row.elimination_period,entry_id:row.elimination_id})}>{row.match_status}</Link>:row.match_status}</td>}<td className="numeric">{money(row.debit)}</td><td className="numeric">{money(row.credit)}</td></tr>)}
 </tbody></table></div>
 {!report.rows.length&&<p className="muted">No supporting records for this selection.</p>}
 <div className="journal-actions">{offset>0&&<Link className="btn" href={href(pair,Math.max(0,offset-limit))}>Previous</Link>}{offset+limit<report.detail_count&&<Link className="btn" href={href(pair,offset+limit)}>Next</Link>}</div></section>}
 </>;
}
