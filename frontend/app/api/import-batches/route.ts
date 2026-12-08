import {cookies} from 'next/headers';
import {NextResponse} from 'next/server';
import {hasSameOrigin} from '../../../lib/request-origin';
const reply=(data:unknown,status=200)=>NextResponse.json(data,{status,headers:{'Cache-Control':'no-store'}});
async function forward(request:Request,method:'GET'|'POST'){
 const token=(await cookies()).get('oneledger_session')?.value,api=process.env.ONELEDGER_API_URL?.replace(/\/$/,'');
 if(!token)return reply({error:'Login required'},401);
 if(!api)return reply({error:'Import service unavailable'},503);
 const q=new URL(request.url).searchParams;
 let body:string|undefined;
 if(method==='GET'){
  if(!/^(?:992580|5090(?:0[1-9]|[1-4][0-9]|50))$/.test(q.get('entity')??'')||(q.has('batch')&&!/^\d{1,10}$/.test(q.get('batch')??'')))return reply({error:'Invalid import reference'},400);
 }else{
  if(!hasSameOrigin(request))return reply({error:'Invalid origin'},403);
  if(request.headers.get('content-type')?.split(';')[0]!=='application/json')return reply({error:'JSON required'},415);
  if(Number(request.headers.get('content-length')??'0')>16000)return reply({error:'Request too large'},413);
  try{
   const reader=request.body?.getReader();if(!reader)return reply({error:'JSON required'},400);
   const dec=new TextDecoder('utf-8',{fatal:true});let size=0;body='';
   for(;;){const p=await reader.read();if(p.done)break;size+=p.value.length;if(size>16000){await reader.cancel();return reply({error:'Request too large'},413);}body+=dec.decode(p.value,{stream:true});}
   body+=dec.decode();JSON.parse(body);
  }catch{return reply({error:'Invalid JSON'},400);}
 }
 try{
  const res=await fetch(api+'/api/v1/accounting/import-batches'+(method==='GET'?'?'+q.toString():''),{method,headers:{Authorization:'Bearer '+token,...(body===undefined?{}:{'Content-Type':'application/json'})},body,cache:'no-store',signal:AbortSignal.timeout(30000)});
  const data=await res.json();return reply(res.ok?data:{error:typeof data.detail==='string'?data.detail:'Check the import request'},res.status);
 }catch{return reply({error:'Import service unavailable; refresh before retrying'},503);}
}
export async function GET(r:Request){return forward(r,'GET');}
export async function POST(r:Request){return forward(r,'POST');}
