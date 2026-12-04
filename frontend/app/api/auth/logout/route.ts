import { SESSION_COOKIE, sessionCookieOptions } from '../../../../lib/session-cookie';
import { hasSameOrigin } from '../../../../lib/request-origin';
import { NextResponse } from 'next/server';
export async function POST(request:Request){
 if(!hasSameOrigin(request))return NextResponse.json({error:'Invalid origin'},{status:403});
 const response=new NextResponse(null,{status:303,headers:{Location:'/login','Cache-Control':'no-store'}});
 response.cookies.set(SESSION_COOKIE,'',{...sessionCookieOptions(request),maxAge:0});
 return response;
}
