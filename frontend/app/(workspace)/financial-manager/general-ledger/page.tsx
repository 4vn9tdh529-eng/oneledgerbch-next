import Link from 'next/link';
import {loadLedger,ledgerUrl,money,PAGE_SIZE,type ReportQuery} from '../../../../lib/ledger-report';
import {LedgerFilters,LedgerWarnings} from '../../../../components/ledger-filters';

export default async function GeneralLedgerHome({searchParams}:{searchParams:Promise<ReportQuery>}){
 const query=await searchParams;
 const view=await loadLedger({...query,account:query.account||undefined});
 const {entities,entity,period,account,offset,report,error}=view;
 const selected=report?.accounts.find(a=>a.key===account);
 const tbUrl='/financial-manager/trial-balance?'+new URLSearchParams({entity,period}).toString();
 return <><div className="heading-line"><div><div className="eyebrow">FINANCIAL MANAGER / GENERAL LEDGER</div><h1>General Ledger</h1><p className="muted">Posted transactions · {entity} · {period}</p></div><div className="journal-actions"><Link className="btn" href={tbUrl}>Trial Balance</Link><Link className="btn" href={'/financial-manager/financial-statements?'+new URLSearchParams({entity,end:period})}>Financial Statements</Link></div></div>
 <LedgerFilters entities={entities} entity={entity} period={period} account={account} accounts={report?.accounts}/>
 {error&&<p className="warning" role="alert">{error}</p>}
 {report&&<><LedgerWarnings report={report}/>
 {report.integrity_errors===0&&<><div className="panel"><h2>{selected?(selected.code??'Unclassified')+' — '+selected.name:account?'Selected historical account':'All accounts'}</h2>
  <div className="totals"><span>Opening net (Dr−Cr) <strong>{money(report.opening)}</strong></span><span>Period debit <strong>{money(report.period_debit)}</strong></span><span>Period credit <strong>{money(report.period_credit)}</strong></span><span>Ending net (Dr−Cr) <strong>{money(report.ending)}</strong></span></div>
  <div className="table-header"><div><strong>Posted activity for {period}</strong><p>Opening balance includes earlier available postings. Ledger record, source transaction and linked source-line identifiers are preserved below.</p></div><span className="environment">POSTED DATA</span></div>
  <div className="table-scroll"><table className="ledger-table"><thead><tr><th>Date</th><th>Account</th><th>Transaction / Record</th><th>Source lineage</th><th>Notes</th><th>Partner</th><th className="numeric">Debit</th><th className="numeric">Credit</th><th>Posted by</th></tr></thead>
  <tbody>{report.rows.map(row=><tr key={row.record_id}><td>{row.date}</td><td><Link className="amount-link" href={ledgerUrl(entity,period,row.account_key)}>{row.code??'Unclassified'} — {row.name}</Link></td><td className="code">{row.transaction_id}<small style={{display:'block'}}>#{row.record_id}</small></td>
   <td>{row.batch_origin==='import'&&row.batch_number!=null?<Link className="amount-link" href={'/csv-import/source?'+new URLSearchParams({entity,batch:String(row.batch_number)})}>Import #{row.batch_number}</Link>:row.batch_origin==='journal'&&row.batch_number!=null?<Link className="amount-link" href={'/journal-entries/lookup?'+new URLSearchParams({entity,batch:String(row.batch_number),kind:'journal'})}>Journal #{row.batch_number}</Link>:<>{row.batch_origin??'Legacy'} {row.batch_number!=null?'#'+row.batch_number:''}</>}{row.source_links.map((s,i)=><small key={i} style={{display:'block'}}>{s.type} #{s.batch} · line {s.line}</small>)}{row.reverses_record_id!=null&&<small style={{display:'block'}}>Reverses record #{row.reverses_record_id}</small>}{row.mapping_revision!=null&&<small style={{display:'block'}}>Mapping revision {row.mapping_revision}</small>}</td>
   <td>{row.notes||'—'}</td><td>{row.intercompany?(row.counterparty??'Unresolved'):'—'}</td><td className="numeric">{money(row.debit)}</td><td className="numeric">{money(row.credit)}</td><td>{row.posted_by??'—'}</td></tr>)}</tbody></table></div>
  {!report.rows.length&&<p className="empty">No posted activity for this selection during the selected month.</p>}
  <div className="journal-actions"><span>{report.rows.length?offset+1:0}–{report.rows.length?offset+report.rows.length:0} of {report.row_count} records</span><span className="grow"/>
   {offset>0&&<Link className="btn" href={ledgerUrl(entity,period,account,Math.max(0,offset-PAGE_SIZE))}>Previous</Link>}
   {offset+PAGE_SIZE<report.row_count&&<Link className="btn" href={ledgerUrl(entity,period,account,offset+PAGE_SIZE)}>Next</Link>}</div>
 </div></>}</>}</>;
}
