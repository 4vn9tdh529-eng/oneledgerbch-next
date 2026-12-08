import {redirect} from 'next/navigation';
import {workspaceUser} from '../../../lib/permissions';
export default async function Journals(){const user=await workspaceUser();redirect(user?.role==='viewer'?'/journal-entries/lookup':'/journal-entries/new');}
