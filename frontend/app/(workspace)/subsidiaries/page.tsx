import PartnerManager from './partner-manager';
import AccountingTable from '../../../components/accounting-table';
import { readAccounting, type Subsidiary } from '../../../lib/accounting';
import { requireAdmin } from '../../../lib/permissions';

export default async function Subsidiaries() {
  await requireAdmin();
  const rows = await readAccounting<Subsidiary[]>('/api/v1/accounting/subsidiaries');
  return <>
    <h1>Subsidiary Registry</h1>
    <p className="muted">Operating subsidiaries and corporate entities in the registry.</p>
    {rows ? <AccountingTable
      columns={[{ label: 'Subsidiary ID', code: true }, { label: 'Subsidiary name' }, { label: 'ERP system' }, { label: 'ERP tier' }, {label:'Partner code',code:true}]}
      filters={[{ column: 2, label: 'ERP system' }, { column: 3, label: 'ERP tier' }]}
      rows={rows.map(row => ({
        id: row.subsidiary_id,
        cells: [row.subsidiary_id, row.subsidiary_name ?? '—', row.erp_system ?? 'Unassigned', row.erp_tier == null ? 'Unassigned' : `Tier ${row.erp_tier}`,row.subsidiary_id==='992580'?'V-CORP':'V-'+row.subsidiary_id.slice(-3)],
      }))}
      emptyMessage="The registry contains no entities."
    /> : <p className="warning" role="alert">The Subsidiary Registry is temporarily unavailable.</p>}
    {rows&&<PartnerManager entities={rows.map(row=>({id:row.subsidiary_id,name:row.subsidiary_name??row.subsidiary_id}))}/>}
  </>;
}
