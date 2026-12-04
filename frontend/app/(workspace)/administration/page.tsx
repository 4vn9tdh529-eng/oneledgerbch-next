import {requireAdmin} from '../../../lib/permissions';
import EmployeeManager from './employee-manager';
export default async function Administration(){await requireAdmin();return <><div className="eyebrow">ACCESS CONTROL</div><h1>Employee Permissions</h1><p className="muted">Approve accounts, assign entities, and manage access. Changes are saved in Supabase.</p><EmployeeManager/></>}
