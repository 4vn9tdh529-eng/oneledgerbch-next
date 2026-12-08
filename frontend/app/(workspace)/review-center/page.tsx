import { workspaceUser } from '../../../lib/permissions';
import { readAccounting, type JournalCatalog } from '../../../lib/accounting';
import ReviewClient from './review-client';
import ImportBatches from '../../../components/import-batches';

export default async function ReviewCenter(){
 const user=await workspaceUser();
 if(!user)return <p className="warning">Sign in to access the Review Center.</p>;
 const catalog=await readAccounting<JournalCatalog>('/api/v1/accounting/journal-catalog');
 if(!catalog)return <p className="warning">Entity catalog unavailable.</p>;
 return <>{user.role==='admin'&&<p className="muted">Manage account mapping approvals in <a href="/erp-mapping">ERP Mapping</a>.</p>}<ReviewClient entities={catalog.entities} canEdit={catalog.can_edit}/><ImportBatches entities={catalog.entities.filter(e=>e.entity_id!=='992580')} reviewOnly canEdit={catalog.can_edit} actor={user.username}/></>;
}
