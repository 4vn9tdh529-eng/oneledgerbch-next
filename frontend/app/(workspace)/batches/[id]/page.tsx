import {redirect,notFound} from 'next/navigation';
import {workspaceUser} from '../../../../lib/permissions';
export default async function Batch({params,searchParams}:{params:Promise<{id:string}>;searchParams:Promise<{entity?:string;kind?:string}>}){
 const user=await workspaceUser();if(!user)notFound();
 const {id}=await params;const q=await searchParams;
 if(!/^[1-9][0-9]{0,9}$/.test(id)||Number(id)>2147483647)notFound();
 const query=new URLSearchParams({batch:id});
 if(typeof q.entity==='string'&&/^(?:992580|5090(?:0[1-9]|[1-4][0-9]|50))$/.test(q.entity))query.set('entity',q.entity);
 if(q.kind==='journal'||q.kind==='import')query.set('kind',q.kind);
 redirect('/journal-entries/lookup?'+query.toString());
}
