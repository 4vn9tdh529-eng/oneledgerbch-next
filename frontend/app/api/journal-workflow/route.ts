import { cookies } from 'next/headers';
import { NextResponse } from 'next/server';
import { hasSameOrigin } from '../../../lib/request-origin';

const ENTITY = /^(?:992580|5090(?:0[1-9]|[1-4][0-9]|50))$/;
const KEY = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const MAX_BYTES = 9_000_000;
const basePath = '/api/v1/accounting/journal-workflow';

function reply(data:unknown,status=200) {
  return NextResponse.json(data,{status,headers:{'Cache-Control':'no-store'}});
}
async function forward(request:Request,method:'GET'|'POST'){
  const query=new URL(request.url).searchParams;
  let route=basePath;
  let body:string|undefined;
  if(method==='GET'&&query.get('action')==='count'){
    if(query.size!==1)return reply({error:'Invalid count request'},400);
    route+='/count';
  }else if(method==='GET'&&query.get('action')==='partners'){
    const entity=query.get('entity')??'';
    if(query.size!==2||!ENTITY.test(entity))return reply({error:'Invalid partner catalog request'},400);
    route+='/partners?'+new URLSearchParams({entity}).toString();
  }else if(method==='GET'){
    const entity=query.get('entity')??'',key=query.get('draft_key');
    if(!ENTITY.test(entity)||(key!==null&&!KEY.test(key)))return reply({error:'Invalid draft reference'},400);
    const clean=new URLSearchParams({entity});
    if(key!==null)clean.set('draft_key',key);
    route+='?'+clean.toString();
  }else{
    if(!hasSameOrigin(request))return reply({error:'Invalid origin'},403);
    const action=query.get('action');
    if(action==='reversal')route+='/reversal';
    else if(action==='partner-alias')route+='/partner-alias';
    else if(action!==null)return reply({error:'Unknown action'},404);
    if(!request.headers.get('content-type')?.includes('application/json'))return reply({error:'JSON required'},415);
  }
  const token=(await cookies()).get('oneledger_session')?.value;
  if(!token)return reply({error:'Login required'},401);
  const api=process.env.ONELEDGER_API_URL?.replace(/\/$/,'');
  if(!api)return reply({error:'Service unavailable'},503);
  if(method==='POST'){
    if(Number(request.headers.get('content-length')??'0')>MAX_BYTES)return reply({error:'Draft too large'},413);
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
        if(total>MAX_BYTES){await reader.cancel();return reply({error:'Draft too large'},413);}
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
    if(!response.ok)return reply({error:typeof data.detail==='string'?data.detail:'Check the draft request.'},response.status);
    return reply(data,response.status);
  }catch{return reply({error:'Draft service unavailable; reload before retrying an uncertain save.'},503);}
}
export async function GET(request:Request){return forward(request,'GET');}
export async function POST(request:Request){return forward(request,'POST');}
