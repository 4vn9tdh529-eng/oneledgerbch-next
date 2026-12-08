import {cookies} from 'next/headers';
import {NextResponse} from 'next/server';
import {hasSameOrigin} from '../../../lib/request-origin';
const MAX=2_000_000;
const reply=(data:unknown,status=200)=>NextResponse.json(data,{status,headers:{'Cache-Control':'no-store'}});
export async function POST(request:Request){
 if(!hasSameOrigin(request))return reply({error:'Invalid origin'},403);
 const q=new URL(request.url).searchParams,entity=q.get('entity')??'',period=q.get('period')??'';
 const filename=q.get('filename');
 if(q.size!==(filename===null?2:3)||(filename!==null&&(!filename||filename.length>255))||!/^(?:992580|5090(?:0[1-9]|[1-4][0-9]|50))$/.test(entity)||!/^\d{4}-(0[1-9]|1[0-2])$/.test(period))return reply({error:'Select an entity and month'},400);
 if(request.headers.get('content-type')?.split(';')[0].trim().toLowerCase()!=='text/csv')return reply({error:'CSV required'},415);
 const token=(await cookies()).get('oneledger_session')?.value;
 if(!token)return reply({error:'Login required'},401);
 const api=process.env.ONELEDGER_API_URL?.replace(/\/$/,'');
 if(!api)return reply({error:'Preview service unavailable'},503);
 const length=request.headers.get('content-length');
 if(length!==null&&!/^\d{1,10}$/.test(length))return reply({error:'Invalid content length'},400);
 if(length!==null&&Number(length)>MAX)return reply({error:'CSV exceeds 2 MB'},413);
 try{
  const reader=request.body?.getReader();
  if(!reader)return reply({error:'Select a CSV file'},400);
  const chunks:Uint8Array[]=[];let size=0;
  for(;;){const part=await reader.read();if(part.done)break;
   size+=part.value.byteLength;if(size>MAX){await reader.cancel();return reply({error:'CSV exceeds 2 MB'},413);}
   chunks.push(part.value);
  }
  const body=new Uint8Array(size);let pos=0;
  for(const chunk of chunks){body.set(chunk,pos);pos+=chunk.byteLength;}
  const res=await fetch(api+'/api/v1/accounting/import-preview?'+new URLSearchParams({entity,period,...(filename===null?{}:{filename})}),{
   method:'POST',headers:{Authorization:'Bearer '+token,'Content-Type':'text/csv'},body,cache:'no-store',signal:AbortSignal.timeout(20000)});
  const data=await res.json();
  return reply(res.ok?data:{error:typeof data.detail==='string'?data.detail:'Check the CSV request'},res.status);
 }catch{return reply({error:'CSV preview service unavailable'},503);}
}
