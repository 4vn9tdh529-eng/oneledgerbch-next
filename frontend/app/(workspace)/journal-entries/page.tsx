import Link from 'next/link';
import JournalClient from './journal-client';
import { workspaceUser } from '../../../lib/permissions';
import { readAccounting, type JournalCatalog } from '../../../lib/accounting';

export default async function Journals(){
  const user = await workspaceUser();
  if (!user) return <><h1>Journal Entries</h1><p className="warning">Sign in to use the entity-specific journal catalog.</p></>;
  const catalog = await readAccounting<JournalCatalog>('/api/v1/accounting/journal-catalog');
  if (!catalog) return <><h1>Journal Entries</h1><p className="warning" role="alert">The journal account catalog is unavailable. Refresh when the accounting service is available.</p></>;
  return <>{catalog.can_edit&&<div className="journal-actions"><Link className="btn" href="/csv-import">Import CSV</Link></div>}<JournalClient username={user.username} catalog={catalog} /></>;
}
