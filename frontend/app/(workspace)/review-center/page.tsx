import { workspaceUser } from '../../../lib/permissions';
import { readAccounting, type JournalCatalog } from '../../../lib/accounting';
import ReviewClient from './review-client';

export default async function ReviewCenter(){
 const user=await workspaceUser();
 if(!user)return <p className="warning">Sign in to access the Review Center.</p>;
 const catalog=await readAccounting<JournalCatalog>('/api/v1/accounting/journal-catalog');
 if(!catalog)return <p className="warning">Entity catalog unavailable.</p>;
 return <>{user.role==='admin'&&<p className="muted">Manage account mapping approvals in <a href="/erp-mapping">ERP Mapping</a>. Import exceptions will be integrated in Phase 6.</p>}<ReviewClient entities={catalog.entities} canEdit={catalog.can_edit}/></>;
}
