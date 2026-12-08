import {notFound} from 'next/navigation';
import JournalSearch from '../../../../components/journal-search';
import {workspaceUser} from '../../../../lib/permissions';
import {readAccounting,type JournalCatalog} from '../../../../lib/accounting';
export default async function JournalPage({searchParams}:{searchParams:Promise<{entity?:string;batch?:string;kind?:string;saved?:string}>}){
 const user=await workspaceUser();if(!user||user.role==='viewer')notFound();
 const catalog=await readAccounting<JournalCatalog>('/api/v1/accounting/journal-catalog');
 if(!catalog)return <p className="warning">Journal catalog unavailable.</p>;
 const q=await searchParams;
 const entity=typeof q.entity==='string'&&catalog.entities.some(e=>e.entity_id===q.entity)?q.entity:undefined;
 const batch=typeof q.batch==='string'&&/^\d+$/.test(q.batch)&&Number(q.batch)>0&&Number(q.batch)<=2147483647?Number(q.batch):undefined;
 const kind=q.kind==='journal'||q.kind==='import'?q.kind:undefined;
 return <JournalSearch key={[entity,batch,kind].join(':')} catalog={catalog} actor={user.username} edit={true} initialBatch={batch} initialEntity={entity} initialKind={kind} saved={q.saved!==undefined}/>;
}
