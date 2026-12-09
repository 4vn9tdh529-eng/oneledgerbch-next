import {notFound} from 'next/navigation';
import JournalSearch from '../../../../components/journal-search';
import {workspaceUser} from '../../../../lib/permissions';
import {readAccounting,type JournalCatalog} from '../../../../lib/accounting';
export default async function JournalPage({searchParams}:{searchParams:Promise<{entity?:string;batch?:string;kind?:string;saved?:string;period?:string;status?:string;creator?:string}>}){
 const user=await workspaceUser();if(!user)notFound();
 const catalog=await readAccounting<JournalCatalog>('/api/v1/accounting/journal-catalog');
 if(!catalog)return <p className="warning">Journal catalog unavailable.</p>;
 const q=await searchParams;
 const entity=typeof q.entity==='string'&&catalog.entities.some(e=>e.entity_id===q.entity)?q.entity:undefined;
 const batch=typeof q.batch==='string'&&/^\d+$/.test(q.batch)&&Number(q.batch)>0&&Number(q.batch)<=2147483647?Number(q.batch):undefined;
 const kind=q.kind==='journal'||q.kind==='import'?q.kind:undefined;
 const period=typeof q.period==='string'&&/^[0-9]{4}-(0[1-9]|1[0-2])$/.test(q.period)&&!q.period.startsWith('0000')?q.period:undefined;
 const status=typeof q.status==='string'&&['draft','rejected','blocked','pending_review','approved','partial','posted','dismissed'].includes(q.status)?q.status:undefined;
 const creator=typeof q.creator==='string'&&q.creator.length<=100?q.creator:undefined;
 return <JournalSearch key={[entity,batch,kind,period,status,creator].join(':')} initialPeriod={period} initialStatus={status} initialCreator={creator} catalog={catalog} actor={user.username} edit={false} initialBatch={batch} initialEntity={entity} initialKind={kind} saved={q.saved!==undefined}/>;
}
