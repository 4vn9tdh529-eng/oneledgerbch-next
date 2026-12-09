import Link from 'next/link';
import { workspaceUser } from '../../../lib/permissions';
import { readAccounting, type JournalCatalog } from '../../../lib/accounting';
import ReviewClient from './review-client';
import ImportBatches from '../../../components/import-batches';

export default async function ReviewCenter({searchParams}:{searchParams:Promise<{view?:string}>}){
 const user=await workspaceUser();
 if(!user)return <p className="warning">Sign in to access the Review Center.</p>;
 const catalog=await readAccounting<JournalCatalog>('/api/v1/accounting/journal-catalog');
 if(!catalog)return <p className="warning">Entity catalog unavailable.</p>;
 const q=await searchParams,view=q.view==='imports'?'imports':'journals';
 const corporate=user.role==='admin'||user.entities.includes('992580');
 return <>
 <div className="heading-line"><div><div className="eyebrow">ACCOUNTING / INTERNAL CONTROLS</div><h1>Review Center</h1><p className="muted">Resolve accounting exceptions and inspect independent decisions.</p></div></div>
 <nav className="workspace-tabs" aria-label="Review workspaces"><Link className={view==='journals'?'selected':''} aria-current={view==='journals'?'page':undefined} href="/review-center?view=journals">Manual journals</Link><Link className={view==='imports'?'selected':''} aria-current={view==='imports'?'page':undefined} href="/review-center?view=imports">CSV imports</Link>{corporate&&<><Link href="/financial-manager/intercompany-reconciliation">Intercompany reconciliation</Link><Link href="/financial-manager/eliminations">Elimination proposals</Link></>}{user.role==='admin'&&<Link href="/erp-mapping">ERP mapping approvals</Link>}</nav>
 <p className="muted">The sidebar attention count covers manual journal and import batches only. Elimination proposals and ERP mappings have separate workspaces. {catalog.can_edit?'Independent review and posting controls remain enforced by the accounting service.':'You have read-only access.'}</p>
 {view==='journals'?<ReviewClient entities={catalog.entities} canEdit={catalog.can_edit}/>:<ImportBatches entities={catalog.entities} reviewOnly canEdit={catalog.can_edit} actor={user.username}/>}
 </>;
}
