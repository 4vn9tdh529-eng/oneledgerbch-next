import {redirect} from 'next/navigation';
export default async function LedgerDetail({params,searchParams}:{params:Promise<{account:string}>;searchParams:Promise<{period?:string;entity?:string}>}){
 const {account}=await params;const q=await searchParams;
 const query=new URLSearchParams();if(q.entity)query.set('entity',q.entity);if(q.period)query.set('period',q.period);
 query.set('account','account:'+account);
 redirect('/financial-manager/general-ledger?'+query.toString());
}
