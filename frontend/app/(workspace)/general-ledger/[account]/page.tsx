import { redirect } from 'next/navigation';
export default async function OldLedger({params,searchParams}:{params:Promise<{account:string}>,searchParams:Promise<Record<string,string|undefined>>}){
 const {account}=await params; const query=await searchParams;
 const qs=new URLSearchParams(); if(query.period)qs.set('period',query.period);if(query.entity)qs.set('entity',query.entity);
 redirect('/financial-manager/general-ledger/'+encodeURIComponent(account)+(qs.size?'?'+qs.toString():''));
}
