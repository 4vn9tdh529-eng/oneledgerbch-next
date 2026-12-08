import {cookies} from 'next/headers';
import {NextResponse} from 'next/server';
const reply=(data:unknown,status=200)=>NextResponse.json(data,{status,headers:{'Cache-Control':'no-store'}});
export async function GET(request:Request){
 const q=new URL(request.url).searchParams;
 const detail=q.get('detail')==='1';q.delete('detail');
 const token=(await cookies()).get('oneledger_session')?.value,api=process.env.ONELEDGER_API_URL?.replace(/\/$/,'');
 if(!token)return reply({error:'Login required'},401);
 if(!api)return reply({error:'Journal search unavailable'},503);
 try{
 const res=await fetch(api+'/api/v1/accounting/'+(detail?'journal-lookup':'journal-search')+'?'+q,{headers:{Authorization:'Bearer '+token},cache:'no-store',signal:AbortSignal.timeout(20000)});
 const data=await res.json();return reply(res.ok?data:{error:typeof data.detail==='string'?data.detail:'Invalid search'},res.status);
 }catch{return reply({error:'Journal search unavailable'},503);}
}
