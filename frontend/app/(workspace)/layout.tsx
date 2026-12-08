import Shell from '../../components/shell';
import {workspaceUser} from '../../lib/permissions';

export const dynamic = 'force-dynamic';

export default async function WorkspaceLayout({children}:{children:React.ReactNode}){
  const user=await workspaceUser();
  return <Shell user={user}>{children}</Shell>;
}
