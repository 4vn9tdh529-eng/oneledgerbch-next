'use client';
import {useState} from 'react';
import Link from 'next/link';
export default function CreateAccount(){
 const [data,set]=useState({full_name:'',username:'',email:'',password:''});
 const [error,setError]=useState('');const [done,setDone]=useState(false);const [busy,setBusy]=useState(false);
 async function submit(e:React.FormEvent){e.preventDefault();setBusy(true);setError('');
 try{const r=await fetch('/api/accounts/request',{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify(data)});
 const j=await r.json();if(!r.ok)throw new Error(j.detail||j.error||'Unable to submit request');setDone(true);
 }catch(e){setError(e instanceof Error?e.message:'Unable to submit request');}finally{setBusy(false);}}
 return <main className="login-screen"><div className="login-card"><div className="eyebrow">BULLDOG CONSOLIDATED HOLDINGS</div><h1>Request an account</h1><p className="muted">Administrator approval is required.</p>
 {done?<><p>Your request has been submitted. Sign in once an administrator approves it.</p><Link href="/login">Back to sign in</Link></>:
 <form onSubmit={submit} className="login-form">{([['full_name','Full name'],['username','Username'],['email','Email'],['password','Password (12+ characters)']] as const).map(([field,label])=><label key={field}>{label}<input required type={field==='password'?'password':field==='email'?'email':'text'} minLength={field==='password'?12:undefined} autoComplete={field==='password'?'new-password':undefined} value={data[field]} onChange={e=>set({...data,[field]:e.target.value})}/></label>)}<button className="btn primary" type="submit" disabled={busy}>{busy?'Submitting…':'Request Account'}</button></form>}
 {error&&<p className="login-error" role="alert">{error}</p>}<p className="login-footnote"><Link href="/login">Back to Sign In</Link></p></div></main>;
}
