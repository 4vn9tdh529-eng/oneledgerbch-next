import ManageAccounts from './manage-accounts';
import { workspaceUser } from '../../../lib/permissions';
import AccountingTable from '../../../components/accounting-table';
import { readAccounting, type CorporateAccount } from '../../../lib/accounting';

export default async function ChartOfAccounts() {
  const user=await workspaceUser();
  const rows = await readAccounting<CorporateAccount[]>('/api/v1/accounting/corporate-accounts');
  return <>
    <h1>Corporate Chart of Accounts</h1>
    {user?.role==='admin'&&<ManageAccounts/>}
    {rows ? <AccountingTable
      columns={[{ label: 'Account code', code: true }, { label: 'Description' }, { label: 'Category' }, { label: 'Status' }, { label: 'Normal balance' }]}
      filters={[{ column: 2, label: 'Category' }, { column: 3, label: 'Status' }]}
      rows={rows.map(row => ({
        id: row.account_code,
        cells: [row.account_code, row.account_name ?? '—', row.category ?? 'Unassigned', row.active ? 'Active' : 'Inactive', row.normal_balance ?? '—'],
      }))}
      emptyMessage="The Corporate Chart of Accounts contains no accounts."
    /> : <p className="warning" role="alert">The Corporate Chart of Accounts is temporarily unavailable.</p>}
  </>;
}
