import JournalClient from './journal-client';
import { workspaceUser } from '../../../lib/permissions';

export default async function Journals(){
  const user=await workspaceUser();
  return <JournalClient username={user?.username??'demo'} role={user?.role??'accountant'} />;
}
