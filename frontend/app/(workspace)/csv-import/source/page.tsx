import Link from 'next/link';
import {notFound} from 'next/navigation';
import {readAccounting} from '../../../../lib/accounting';
import {money} from '../../../../lib/ledger-report';
type Source={batch_id:number;entity:string;filename:string;period:string|null;uploader:string;file_sha256:string;corporate:boolean;total_rows:number;rows:{record_id:number;transaction_id:string;source_line:number|null;source_account:string|null;corporate_account:string|null;date:string;debit:string;credit:string;notes:string|null;partner:string|null;posted_by:string|null;posted_at:string|null}[]};
export default async function ImportSource({searchParams}:{searchParams:Promise<{entity?:string;batch?:string;offset?:string}>}){
 const q=await searchParams;
 const entity=q.entity??'',batch=q.batch??'',offset=Number(q.offset??'0');
 if(typeof entity!=='string'||typeof batch!=='string'||!/^(?:992580|5090(?:0[1-9]|[1-4][0-9]|50))$/.test(entity)||!/^\d{1,10}$/.test(batch)||Number(batch)>2147483647||Number(batch)<1||!Number.isSafeInteger(offset)||offset<0||offset>10000000)notFound();
 const data=await readAccounting<Source>(`/api/v1/accounting/import-source?${new URLSearchParams({entity,batch,offset:String(offset)})}`);
 const href=(n:number)=>'/csv-import/source?'+new URLSearchParams({entity,batch,offset:String(n)});
 return <><div className="heading-line"><div><div className="eyebrow">ACCOUNTING / IMPORT SOURCE</div><h1>Import #{batch}</h1><p className="muted">Posted source transactions · {entity}</p></div><Link className="btn" href={'/financial-manager/general-ledger?'+new URLSearchParams({entity,...(data?.period?{period:data.period}:{})})}>General Ledger</Link></div>
 {!data?<p className="warning">Posted import source unavailable.</p>:<div className="panel"><h2>{data.filename}</h2><p className="muted">Uploaded by {data.uploader} · {data.period??'Historical period'}</p><p className="muted" style={{overflowWrap:'anywhere'}}>SHA-256: {data.file_sha256}</p><p>Only posted source lines appear here. Unposted or rejected lines are excluded.</p>
 <div className="table-scroll"><table className="ledger-table"><thead><tr><th>CSV line</th><th>Transaction / record</th><th>Source account</th>{data.corporate&&<th>Corporate account</th>}<th>Date</th><th>Debit</th><th>Credit</th><th>Partner</th><th>Notes</th><th>Posted by</th></tr></thead><tbody>{data.rows.map(r=><tr key={r.record_id}><td>{r.source_line??'—'}</td><td>{r.transaction_id} · #{r.record_id}</td><td>{r.source_account??'Unclassified'}</td>{data.corporate&&<td>{r.corporate_account??'—'}</td>}<td>{r.date}</td><td>{money(r.debit)}</td><td>{money(r.credit)}</td><td>{r.partner??'—'}</td><td>{r.notes??'—'}</td><td>{r.posted_by??'—'}</td></tr>)}</tbody></table></div>
 <div className="journal-actions"><span>{data.rows.length?offset+1:0}–{data.rows.length?offset+data.rows.length:0} of {data.total_rows}</span>{offset>0&&<Link className="btn" href={href(Math.max(0,offset-100))}>Previous</Link>}{offset+100<data.total_rows&&<Link className="btn" href={href(offset+100)}>Next</Link>}</div></div>}</>;
}
