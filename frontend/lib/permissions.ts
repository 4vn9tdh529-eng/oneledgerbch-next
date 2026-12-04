import { cache } from 'react';
import { cookies } from 'next/headers';
import { notFound, redirect } from 'next/navigation';
export async function requireAdmin() {
  const user = await workspaceUser();
  if (user?.role !== 'admin') notFound();
}

export type WorkspaceUser={username:string;role:'admin'|'accountant'|'viewer';entities:string[]};
export const workspaceUser = cache(async (): Promise<WorkspaceUser | null> => {
  const api=process.env.ONELEDGER_API_URL?.replace(/\/$/,'');
  if(!api){
    if(process.env.NODE_ENV === 'production') notFound();
    return null;
  }
  const token=(await cookies()).get('oneledger_session')?.value;
  if(!token)redirect('/login');
  let response:Response;
  try {response=await fetch(`${api}/api/v1/auth/me`,{
    headers:{Authorization:`Bearer ${token}`},cache:'no-store',signal:AbortSignal.timeout(8000)
  });} catch {throw new Error('Authentication service unavailable');}
  if(response.status===401)redirect('/login');
  if(!response.ok)throw new Error('Authentication service unavailable');
  const user=await response.json() as WorkspaceUser;
  if(!user || !['admin','accountant','viewer'].includes(user.role))redirect('/login');
  return user;
});
