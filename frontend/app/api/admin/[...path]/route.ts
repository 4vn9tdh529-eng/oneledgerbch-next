import { hasSameOrigin } from '../../../../lib/request-origin';
import {NextResponse} from 'next/server';
import {cookies} from 'next/headers';
const paths:Record<string,{route:string;method:'GET'|'POST'}>={
 employees:{route:'/api/v1/admin/employees',method:'GET'},
 'employees/decision':{route:'/api/v1/admin/employees/decision',method:'POST'},
 'employees/permissions':{route:'/api/v1/admin/employees/permissions',method:'POST'},
 recoveries:{route:'/api/v1/admin/recoveries',method:'GET'},
 'recoveries/issue':{route:'/api/v1/admin/recoveries/issue',method:'POST'},
};
async function forward(request:Request,method:'GET'|'POST',path:string[]){
 const key = path.join('/');
 const mapping = /^erp-mappings\/[1-4]\/(approvals|history)$/.exec(key);
 const chosen = mapping
  ? {route: `/api/v1/admin/${key}`, method: mapping[1] === 'approvals' ? 'POST' : 'GET'}
  : Object.hasOwn(paths, key) ? paths[key] : undefined;
 if(!chosen||chosen.method!==method)return NextResponse.json({error:'Not found'},{status:404});
 if(method==='POST'&&!hasSameOrigin(request))return NextResponse.json({error:'Invalid origin'},{status:403});
 const token=(await cookies()).get('oneledger_session')?.value;
 if(!token)return NextResponse.json({error:'Login required'},{status:401});
 const api=process.env.ONELEDGER_API_URL?.replace(/\/$/,'');if(!api)return NextResponse.json({error:'Service unavailable'},{status:503});
 let body:string|undefined;
 if(method==='POST'){
  if(!request.headers.get('content-type')?.includes('application/json'))return NextResponse.json({error:'JSON required'},{status:415});
  try{body=JSON.stringify(await request.json());}catch{return NextResponse.json({error:'Invalid request'},{status:400});}
 }
 const query = mapping?.[1] === 'history'
  ? new URLSearchParams({source_code: new URL(request.url).searchParams.get('source_code') ?? ''}).toString()
  : '';
 try{const res=await fetch(api+chosen.route+(query ? `?${query}` : ''),{method,headers:{Authorization:`Bearer ${token}`,...(body?{'Content-Type':'application/json'}:{})},body,cache:'no-store',signal:AbortSignal.timeout(15000)});
 const data=await res.json();return NextResponse.json(data,{status:res.status,headers:{'Cache-Control':'no-store'}});}
 catch{return NextResponse.json({error:'Backend unavailable'},{status:503});}
}
export async function GET(request:Request,{params}:{params:Promise<{path:string[]}>}){return forward(request,'GET',(await params).path);}
export async function POST(request:Request,{params}:{params:Promise<{path:string[]}>}){return forward(request,'POST',(await params).path);}
