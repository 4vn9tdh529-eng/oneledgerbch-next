import Link from 'next/link';
import {notFound} from 'next/navigation';
import {workspaceUser} from '../../../lib/permissions';
import {readAccounting,type JournalCatalog} from '../../../lib/accounting';
import ImportClient from './import-client';
export default async function Imports(){
 const user=await workspaceUser();
 if(!user||user.role==='viewer')notFound();
 const catalog=await readAccounting<JournalCatalog>('/api/v1/accounting/journal-catalog');
 return <><div className="heading-line"><div><div className="eyebrow">ACCOUNTING / CSV IMPORT</div><h1>CSV Import Manager</h1><p className="muted">Validate exported ERP transactions before posting.</p></div><Link className="btn" href="/journal-entries">Journal Entries</Link></div>
 {catalog?<ImportClient actor={user.username} entities={catalog.entities.filter(e=>e.entity_id!=='992580')} />:<p className="warning">Entity catalog unavailable.</p>}</>;
}
