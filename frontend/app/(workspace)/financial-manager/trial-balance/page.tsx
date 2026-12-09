import Link from 'next/link';
import {loadLedger,ledgerUrl,money,cents,type ReportQuery} from '../../../../lib/ledger-report';
import {LedgerFilters,LedgerWarnings} from '../../../../components/ledger-filters';
export default async function TrialBalance({searchParams}:{searchParams:Promise<ReportQuery>}){
 const {entities,entity,period,report,error}=await loadLedger(await searchParams,true);
 const balanced=report&&report.integrity_errors===0&&cents(report.tb_debit)===cents(report.tb_credit);
 return <><div className="heading-line"><div><div className="eyebrow">FINANCIAL MANAGER / TRIAL BALANCE</div><h1>Trial Balance</h1><p className="muted">Posted balances · {entity} · through {period}</p></div><div className="journal-actions">{report&&report.integrity_errors===0&&<span className="pill">{balanced?'BALANCED':'OUT OF BALANCE'}</span>}<Link className="btn" href={'/financial-manager/financial-statements?'+new URLSearchParams({entity,end:period})}>Financial Statements</Link></div></div>
 <LedgerFilters entities={entities} entity={entity} period={period} trialBalance/>
 {error&&<p className="warning" role="alert">{error}</p>}
 {report&&<><LedgerWarnings report={report}/>{report.integrity_errors===0&&<div className="panel"><div className="table-header"><div><strong>Account balances</strong><p>Click a balance to see the supporting General Ledger activity and opening balance. This is an unadjusted trial balance of available posted history.</p></div><span className="environment">POSTED DATA</span></div>
 <div className="table-scroll"><table className="ledger-table"><thead><tr><th>Account Code</th><th>Account Name</th><th className="numeric">Opening net</th><th className="numeric">Period Debit</th><th className="numeric">Period Credit</th><th className="numeric">Debit Balance</th><th className="numeric">Credit Balance</th></tr></thead>
 <tbody>{report.accounts.map(a=><tr key={a.key}><td className="code"><Link className="amount-link" href={ledgerUrl(entity,period,a.key)}>{a.code??'Unclassified'}</Link></td><td><Link className="amount-link" href={ledgerUrl(entity,period,a.key)}>{a.name}</Link></td><td className="numeric">{money(a.opening)}</td><td className="numeric">{money(a.period_debit)}</td><td className="numeric">{money(a.period_credit)}</td><td className="numeric"><Link className="amount-link" href={ledgerUrl(entity,period,a.key)}>{money(a.debit_balance)}</Link></td><td className="numeric"><Link className="amount-link" href={ledgerUrl(entity,period,a.key)}>{money(a.credit_balance)}</Link></td></tr>)}</tbody>
 <tfoot><tr><td colSpan={2}>TOTAL</td><td className="numeric">{money(report.opening)}</td><td className="numeric">{money(report.period_debit)}</td><td className="numeric">{money(report.period_credit)}</td><td className="numeric">{money(report.tb_debit)}</td><td className="numeric">{money(report.tb_credit)}</td></tr></tfoot></table></div>
 {!report.accounts.length&&<p className="empty">No posted balances through this period. A zero balance does not establish that all source data has been imported.</p>}
 </div>}</>}</>;
}
