import Link from 'next/link';
import {notFound} from 'next/navigation';
import JournalClient from '../journal-client';
import {workspaceUser} from '../../../../lib/permissions';
import {readAccounting,type JournalCatalog} from '../../../../lib/accounting';
export default async function NewJournal(){const user=await workspaceUser();if(!user||user.role==='viewer')notFound();const catalog=await readAccounting<JournalCatalog>('/api/v1/accounting/journal-catalog');return catalog?<><div className="journal-actions"><Link className="btn" href="/csv-import">Import CSV</Link></div><JournalClient username={user.username} catalog={catalog}/></>:<p className="warning">Journal catalog unavailable.</p>;}
