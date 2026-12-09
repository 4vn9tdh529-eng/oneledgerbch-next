'use client';
import Link from 'next/link';
import {useEffect,useState} from 'react';
import { usePathname } from 'next/navigation';
import { LayoutDashboard, FileSpreadsheet, Building2, ShieldCheck, ChevronRight, Layers3, ArrowLeftRight, Landmark, BookOpen, FileText, LogOut, ClipboardCheck } from 'lucide-react';
type User = {username:string; role:'admin'|'accountant'|'viewer'; entities:string[]};
const financial = [
 {url:'/financial-manager/trial-balance',title:'Trial Balance',Icon:Landmark},
 {url:'/financial-manager/general-ledger',title:'General Ledger',Icon:BookOpen},
 {url:'/financial-manager/financial-statements',title:'Financial Statements',Icon:FileText},
 {url:'/financial-manager/intercompany-reconciliation',title:'Intercompany Reconciliation',Icon:ArrowLeftRight,corporateOnly:true},
 {url:'/financial-manager/eliminations',title:'Elimination Journal',Icon:ClipboardCheck,corporateOnly:true},
];
const mainNav = [
 {url:'/dashboard',title:'Dashboard',Icon:LayoutDashboard},
 {url:'/journal-entries',title:'Journal Entries',Icon:FileSpreadsheet},
 {url:'/csv-import',title:'CSV Import Manager',Icon:FileSpreadsheet,writerOnly:true},
 {url:'/review-center',title:'Review Center',Icon:ClipboardCheck},
 {url:'/subsidiaries',title:'Subsidiary Registry',Icon:Building2,adminOnly:true},
 {url:'/chart-of-accounts',title:'Corporate Chart of Accounts',Icon:BookOpen,corporateOnly:true},
 {url:'/erp-mapping',title:'ERP Mapping',Icon:ArrowLeftRight,adminOnly:true},
 {url:'/administration',title:'Administration',Icon:ShieldCheck,adminOnly:true},
];
export default function Shell({children,user}:{children:React.ReactNode,user:User|null}) {
 const path=usePathname();
 const [reviewCount,setReviewCount]=useState<number|null>(null);
 const corporate=!!user&&(user.role==='admin'||user.entities.includes('992580'));
 const reviewer=!!user&&(user.role==='admin'||(user.role==='accountant'&&user.entities.includes('992580')));
 useEffect(()=>{
  if(!reviewer){setReviewCount(null);return;}
  let active=true;let seq=0;let controller:AbortController|undefined;
  const refresh=async()=>{if(document.visibilityState==='hidden')return;const request=++seq;controller?.abort();controller=new AbortController();try{
   const res=await fetch('/api/journal-workflow?action=count',{cache:'no-store',signal:controller.signal});
   if(!res.ok)throw Error('Count unavailable');const data=await res.json();
   if(!Number.isSafeInteger(data.count)||data.count<0)throw Error('Invalid count');
   if(active&&request===seq)setReviewCount(data.count);
  }catch{if(active&&request===seq)setReviewCount(null);}};
  void refresh();const timer=window.setInterval(()=>{if(document.visibilityState==='visible')void refresh();},30000);
  const focus=()=>{void refresh();};window.addEventListener('focus',focus);window.addEventListener('oneledger:review-changed',focus);document.addEventListener('visibilitychange',focus);
  return()=>{active=false;controller?.abort();document.removeEventListener('visibilitychange',focus);window.clearInterval(timer);window.removeEventListener('focus',focus);window.removeEventListener('oneledger:review-changed',focus);};
 },[reviewer,user?.username]);
 const isFinancial=path.startsWith('/financial-manager') || path.startsWith('/general-ledger/');
 const reviewAttention=reviewCount!==null&&reviewCount>0
  ?reviewCount+' journal or import batches requiring your attention'
  :undefined;
 const current=path.startsWith('/batches') ? 'Journal Entries' : path.startsWith('/financial-manager') ? 'Financial Manager' : (mainNav.find(x=>path.startsWith(x.url))?.title ?? 'Dashboard');
 const mainLinks = mainNav.filter(item => {
  if (item.writerOnly) return user?.role === 'admin' || user?.role === 'accountant';
  if (item.adminOnly) return user?.role === 'admin';
  if (item.corporateOnly) return user?.role === 'admin' || user?.entities.includes('992580');
  return true;
 });

 return <div className="app-shell"><aside className="sidebar">
   <div className="brand"><div className="brand-symbol"><Layers3 size={22}/></div><div><div className="brand-title">OneLedger</div><div className="brand-sub">BULLDOG HOLDINGS</div></div></div>
   <div className="nav-caption">WORKSPACE</div><nav>
   {mainLinks.slice(0,2).map(({url,title,Icon})=><Link className={'nav-item '+(path.startsWith(url)?'active':'')} href={url} key={url} aria-label={title} aria-current={path.startsWith(url)?'page':undefined} title={title}><Icon size={17}/><span>{title}</span></Link>)}
   {path.startsWith('/journal-entries')&&<div className="subnav">{(user?.role==='viewer'?[{url:'/journal-entries/lookup',title:'Look Up Journal Entry'}]:[{url:'/journal-entries/new',title:'New Journal Entry'},{url:'/journal-entries/edit',title:'Edit Journal Entry'},{url:'/journal-entries/lookup',title:'Look Up Journal Entry'}]).map(({url,title})=><Link key={url} href={url} title={title} aria-label={title} aria-current={path===url?'page':undefined} className={'nav-item sub-item '+(path===url?'sub-active':'')}><FileSpreadsheet size={15}/><span>{title}</span></Link>)}</div>}
   <Link href="/financial-manager/trial-balance" aria-label="Financial Manager" title="Financial Manager" className={'nav-item '+(isFinancial?'active':'')}><Landmark size={17}/><span>Financial Manager</span>{isFinancial&&<ChevronRight size={14} className="nav-end"/>}</Link>
   {isFinancial && <div className="subnav">{financial.filter(item=>!item.corporateOnly||corporate).map(({url,title,Icon})=><Link key={url} href={url} title={title} aria-label={title} aria-current={path===url?'page':undefined} className={'nav-item sub-item '+(path.startsWith(url)?'sub-active':'')}><Icon size={15}/><span>{title}</span></Link>)}</div>}
   {mainLinks.slice(2).map(({url,title,Icon})=><Link className={'nav-item '+(path.startsWith(url)?'active':'')} href={url} key={url} aria-label={title} title={title} aria-current={path.startsWith(url)?'page':undefined} aria-description={url==='/review-center'?reviewAttention:undefined}><Icon size={17}/><span>{title}</span>{url==='/review-center'&&reviewAttention&&reviewCount!==null&&<span aria-label={reviewAttention} title={reviewAttention} style={{marginLeft:'auto',borderRadius:12,background:'#c2410c',color:'#fff',padding:'2px 7px',fontSize:11,fontWeight:700,whiteSpace:'nowrap'}}>{reviewCount>99?'99+':reviewCount}</span>}</Link>)}
   </nav>
   <div className="sidebar-bottom"><div className="avatar">{user?.username.slice(0,2).toUpperCase() ?? 'OL'}</div><div><strong>{user?.username ?? 'Not connected'}</strong><small>{user ? `${user.role.toUpperCase()} · ${corporate?'Corporate scope':user.entities.length+' assigned'}` : 'Sign in to access accounting data'}</small></div>{user&&<form action="/api/auth/logout" method="POST"><button title="Sign out" className="logout-button" type="submit"><LogOut size={17}/></button></form>}</div>
 </aside><div className="main-area"><header className="topbar"><span>OneLedger <ChevronRight size={14}/> {current}</span><div><span className="environment">{user ? 'AUTHENTICATED · BETA 1' : 'NOT CONNECTED'}</span><span className="topbar-user">Bulldog Consolidated Holdings</span></div></header><main className="page-container">{children}</main></div>
 </div>;
}
