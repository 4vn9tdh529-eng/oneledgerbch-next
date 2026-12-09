import {cookies} from 'next/headers';
import {NextResponse} from 'next/server';
const reply=(data:unknown,status=200)=>NextResponse.json(data,{status,headers:{'Cache-Control':'no-store'}});
export async function GET(request:Request){
 const q=new URL(request.url).searchParams;
 const keys=['entity','kind','mode','end','compare','export','basis'];
 if(Array.from(q.keys()).some(k=>!keys.includes(k)||q.getAll(k).length!==1))return reply({error:'Invalid report filters'},400);
 const token=(await cookies()).get('oneledger_session')?.value,api=process.env.ONELEDGER_API_URL?.replace(/\/$/,'');
 if(!token)return reply({error:'Sign in again'},401);
 if(!api)return reply({error:'Financial statements unavailable'},503);
 try{
  const res=await fetch(api+'/api/v1/accounting/financial-statements?'+q.toString(),{headers:{Authorization:'Bearer '+token},cache:'no-store',signal:AbortSignal.timeout(30000)});
  if(!res.ok){const data=await res.json();return reply({error:typeof data.detail==='string'?data.detail:'Check the statement selection'},res.status);}
  if(q.get('export')==='xlsx'){
   if(res.headers.get('content-type')?.split(';')[0]!=='application/vnd.openxmlformats-officedocument.spreadsheetml.sheet')return reply({error:'Excel export unavailable'},502);
   return new NextResponse(await res.arrayBuffer(),{headers:{'Cache-Control':'no-store','Content-Type':'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet','Content-Disposition':res.headers.get('content-disposition')??'attachment; filename="OneLedger-Statement.xlsx"'}});
  }
  return reply(await res.json());
 }catch{return reply({error:'Financial statements unavailable'},503);}
}
