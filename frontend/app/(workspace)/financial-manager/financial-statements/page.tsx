import Link from 'next/link';
import StatementClient from './statement-client';
import {workspaceUser} from '../../../../lib/permissions';
import {readAccounting,type JournalCatalog} from '../../../../lib/accounting';
export default async function FinancialStatements({searchParams}:{searchParams:Promise<Record<string,string|undefined>>}){
 const user=await workspaceUser();
 if(!user)return <p className="warning">Sign in to access financial statements.</p>;
 const catalog=await readAccounting<JournalCatalog>('/api/v1/accounting/journal-catalog');
 if(!catalog)return <p className="warning">Entity catalog unavailable. No report has been generated.</p>;
 const corporate=user.role==='admin'||user.entities.includes('992580');
 const entities=catalog.entities.map(e=>({entity_id:e.entity_id,name:e.name}));
 if(corporate)entities.push({entity_id:'509000',name:'Group reporting (provisional)'});
 const raw=await searchParams;
 const initial=Object.fromEntries(Object.entries(raw).filter(([k,v])=>['entity','kind','mode','end','compare','basis'].includes(k)&&typeof v==='string'));
 return <>{corporate&&<div className="journal-actions"><Link className="btn" href="/financial-manager/intercompany-reconciliation">Intercompany Reconciliation</Link><Link className="btn" href="/financial-manager/eliminations">Elimination Journal</Link></div>}<StatementClient key={JSON.stringify(initial)} entities={entities} initial={initial}/></>;
}
