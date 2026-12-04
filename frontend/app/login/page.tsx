'use client';
import {useState} from 'react';
import Link from 'next/link';
export default function Login(){
 const [username,setUsername]=useState('');const [password,setPassword]=useState('');
 const [busy,setBusy]=useState(false);const [error,setError]=useState('');
 async function submit(e:React.FormEvent<HTMLFormElement>){e.preventDefault();setBusy(true);setError('');
  try {const response=await fetch('/api/auth/login',{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({username,password})});
   if(!response.ok){setError(response.status===401?'Invalid credentials or account not approved.':response.status===429?'Too many sign-in attempts. Try again later.':'Sign-in service unavailable.');return;}
   window.location.replace('/dashboard');
  }catch{setError('Unable to connect to OneLedger.');}finally{setBusy(false);setPassword('');}
 }
 return <main className="login-screen"><div className="login-card"><div className="eyebrow">BULLDOG CONSOLIDATED HOLDINGS</div><h1>OneLedger</h1><p className="muted">Sign in to your accounting workspace</p><form onSubmit={submit} className="login-form"><label>Username<input required autoComplete="username" value={username} onChange={e=>setUsername(e.target.value)}/></label><label>Password<input required type="password" autoComplete="current-password" value={password} onChange={e=>setPassword(e.target.value)}/></label><button disabled={busy} className="btn primary" type="submit">{busy?'Signing in…':'Sign In'}</button></form>{error&&<p className="login-error" role="alert">{error}</p>}<p className="login-footnote"><Link href="/create-account">Request an account</Link> · <Link href="/forgot-password">Forgot password?</Link></p><p className="login-footnote">Accounts require administrator approval. Accounting reports still show demo data.</p></div></main>;
}
