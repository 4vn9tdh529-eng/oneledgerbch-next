import { cookies } from 'next/headers';
import { NextResponse } from 'next/server';
import { hasSameOrigin } from '../../../lib/request-origin';

const MAX_BYTES = 200_000;
const basePath = '/api/v1/accounting/eliminations';

function reply(data:unknown,status=200) {
  return NextResponse.json(data,{status,headers:{'Cache-Control':'no-store'}});
}
async function forward(request:Request,method:'GET'|'POST'){
  const query=new URL(request.url).searchParams;
  let route=basePath;
  let body:string|undefined;
  if(!hasSameOrigin(request))return reply({error:'Invalid origin'},403);
  const action=query.get('action');
  if(action==='decision'&&query.size===1)route+='/decision';
  else if(query.size!==0)return reply({error:'Unknown action'},404);
  if(!request.headers.get('content-type')?.includes('application/json'))return reply({error:'JSON required'},415);
  const token=(await cookies()).get('oneledger_session')?.value;
  if(!token)return reply({error:'Login required'},401);
  const api=process.env.ONELEDGER_API_URL?.replace(/\/$/,'');
  if(!api)return reply({error:'Service unavailable'},503);
  if(method==='POST'){
    if(Number(request.headers.get('content-length')??'0')>MAX_BYTES)return reply({error:'Adjustment too large'},413);
    try{
      const reader=request.body?.getReader();
      if(!reader)return reply({error:'JSON required'},400);
      const decoder=new TextDecoder('utf-8',{fatal:true});
      const chunks:string[]=[];
      let total=0;
      for(;;){
        const part=await reader.read();
        if(part.done)break;
        total+=part.value.byteLength;
        if(total>MAX_BYTES){await reader.cancel();return reply({error:'Adjustment too large'},413);}
        chunks.push(decoder.decode(part.value,{stream:true}));
      }
      chunks.push(decoder.decode());
      body=chunks.join('');
      JSON.parse(body);
    }catch{return reply({error:'Invalid JSON'},400);}
  }
  try{
    const response=await fetch(api+route,{method,headers:{Authorization:'Bearer '+token,
      ...(body!==undefined?{'Content-Type':'application/json'}:{})},body,cache:'no-store',signal:AbortSignal.timeout(20000)});
    const data=await response.json();
    // Do not reflect detailed validation input (journal notes etc.) in error responses.
    if(!response.ok)return reply({error:typeof data.detail==='string'?data.detail:'Check the adjustment request.'},response.status);
    return reply(data,response.status);
  }catch{return reply({error:'Adjustment service unavailable; reload before retrying an uncertain save.'},503);}
}
export async function POST(request:Request){return forward(request,'POST');}
