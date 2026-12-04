import { SESSION_COOKIE, sessionCookieOptions } from '../../../../lib/session-cookie';
import { hasSameOrigin } from '../../../../lib/request-origin';
import { NextResponse } from 'next/server';
export async function POST(request: Request) {
  const api=process.env.ONELEDGER_API_URL?.replace(/\/$/,'');
  if(!api)return NextResponse.json({error:'Authentication not configured'},{status:503});
  const origin=request.headers.get('origin');
  if(origin && !hasSameOrigin(request))return NextResponse.json({error:'Invalid origin'},{status:403});
  const contentType=request.headers.get('content-type')||'';
  if(!contentType.toLowerCase().includes('application/json'))return NextResponse.json({error:'JSON request required'},{status:415});
  let body:unknown;try{body=await request.json();}catch{return NextResponse.json({error:'Invalid request'},{status:400});}
  if(!body || typeof body!=='object' || !('username' in body) || !('password' in body) || typeof body.username!=='string' || typeof body.password!=='string')return NextResponse.json({error:'Invalid request'},{status:400});
  try{
    const response=await fetch(`${api}/api/v1/auth/login`,{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify(body),cache:'no-store',signal:AbortSignal.timeout(10000)});
    if(!response.ok)return NextResponse.json({error:response.status===429?'Too many sign-in attempts. Please try again later.':'Sign in failed'},{status:response.status===401?401:response.status===429?429:503});
    const data=await response.json() as {access_token?:string;expires_in?:number};
    if(!data.access_token)return NextResponse.json({error:'Invalid server response'},{status:502});
    const output=NextResponse.json({ok:true},{headers:{'Cache-Control':'no-store'}});
    output.cookies.set(SESSION_COOKIE,data.access_token,{...sessionCookieOptions(request),maxAge:Math.min(data.expires_in??28800,28800)});
    return output;
  }catch{return NextResponse.json({error:'Sign in service unavailable'},{status:503});}
}
