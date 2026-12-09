import Link from 'next/link';
import StatementClient from './statement-client';
import {workspaceUser} from '../../../../lib/permissions';
export default async function FinancialStatements(){
 const user=await workspaceUser();
 const corporate=user?.role==='admin'||user?.entities.includes('992580');
 return <>{corporate&&<div className="journal-actions"><Link className="btn" href="/financial-manager/intercompany-reconciliation">Intercompany Reconciliation</Link><Link className="btn" href="/financial-manager/eliminations">Elimination Journal</Link></div>}<StatementClient/></>;
}
