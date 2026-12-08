import type {LedgerAccount,LedgerReport} from '../lib/ledger-report';
export function LedgerFilters({entities,entity,period,account,accounts=[],trialBalance=false}:{entities:{entity_id:string;name:string}[];entity:string;period:string;account?:string;accounts?:LedgerAccount[];trialBalance?:boolean}){
 return <form className="panel accounting-controls" method="GET">
  <label>Posting entity <select name="entity" defaultValue={entity} required>{entities.map(e=><option key={e.entity_id} value={e.entity_id}>{e.entity_id} — {e.name}</option>)}</select></label>
  <label>Through period <input type="month" name="period" defaultValue={period} required/></label>
  {!trialBalance&&<label>Account <select name="account" defaultValue={account??''}><option value="">All accounts</option>{accounts.map(a=><option key={a.key} value={a.key}>{a.code??'Unclassified'} — {a.name}</option>)}</select></label>}
  <button className="btn primary" type="submit">Apply Filters</button>
 </form>;
}
export function LedgerWarnings({report}:{report:LedgerReport}){
 return <>{report.integrity_errors>0&&<div className="warning" role="alert">Reporting blocked: {report.integrity_errors} posted records have an invalid accounting period or amount. Resolve these before using balances.</div>}
 {report.inferred_period_rows>0&&<p className="warning">{report.inferred_period_rows} historical records lack a posting month; the recorded transaction month is used provisionally.</p>}
 {report.missing_source_rows>0&&<p className="warning">{report.missing_source_rows} historical lines lack a local source account. They are included in a separate unclassified balance, not silently remapped.</p>}
 <p className="muted">Single-entity posted activity only. USD demo convention; no foreign-currency translation or consolidation. Balances are cumulative from available ledger history, not a certified opening balance.</p></>;
}
