import { hasSameOrigin } from '../../../../lib/request-origin';
import {NextResponse} from 'next/server';
const routes:Record<string,string>={request:'/api/v1/accounts/request',recovery:'/api/v1/accounts/recovery',reset:'/api/v1/accounts/reset'};
export async function POST(request:Request,{params}:{params:Promise<{action:string}>}){
 const {action}=await params;
 if(!Object.hasOwn(routes,action))return NextResponse.json({error:'Not found'},{status:404});
 if(!hasSameOrigin(request))return NextResponse.json({error:'Invalid origin'},{status:403});
 if(!request.headers.get('content-type')?.includes('application/json'))return NextResponse.json({error:'JSON required'},{status:415});
 const api=process.env.ONELEDGER_API_URL?.replace(/\/$/,'');if(!api)return NextResponse.json({error:'Service unavailable'},{status:503});
 let data:unknown;try{data=await request.json();}catch{return NextResponse.json({error:'Invalid request'},{status:400});}
 try{const res=await fetch(api+routes[action],{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify(data),cache:'no-store',signal:AbortSignal.timeout(15000)});
 const body=await res.json();return NextResponse.json(body,{status:res.status});}
 catch{return NextResponse.json({error:'Service unavailable'},{status:503});}
}
