import { cookies } from 'next/headers';
import { notFound, redirect } from 'next/navigation';

export type Subsidiary = {
  subsidiary_id: string;
  subsidiary_name: string | null;
  erp_system: string | null;
  erp_tier: number | null;
};

export type CorporateAccount = {
  account_code: string;
  account_name: string | null;
  category: string | null;
  active: boolean;
  normal_balance: string | null;
};

export type ErpMapping = {
  source_code: string;
  corporate_code: string;
  account_name: string | null;
  revision: number;
  approved_by: string | null;
  approved_at: string | null;
};

export type MappingTier = {
  mappings: ErpMapping[];
  unverified_count: number;
  approvals_enabled: boolean;
};

export type MappingHistoryEvent = {
  revision: number;
  action: 'create' | 'approve_legacy' | 'replace';
  actor: string;
  occurred_at: string;
  before_state: { corporate_code: string } | null;
  after_state: { corporate_code: string };
};

export type JournalCatalog = {
  mode: 'local' | 'corporate';
  can_edit: boolean;
  entities: {entity_id: string; name: string; catalog_key: string | null}[];
  catalogs: Record<string, {code: string; name: string}[]>;
};

type AccountingPath = '/api/v1/accounting/journal-catalog'
  | '/api/v1/accounting/subsidiaries'
  | '/api/v1/accounting/corporate-accounts'
  | `/api/v1/accounting/ledger-report?${string}`
  | `/api/v1/accounting/dashboard?${string}`
  | `/api/v1/accounting/journal-search?${string}`
  | '/api/v1/accounting/journal-workflow/count'
  | `/api/v1/accounting/import-source?${string}`
  | `/api/v1/accounting/financial-statement-detail?${string}`
  | `/api/v1/accounting/intercompany-reconciliation?${string}`
  | `/api/v1/accounting/eliminations?${string}`
  | `/api/v1/admin/erp-mappings/${number}`;

export async function readAccounting<T>(path: AccountingPath): Promise<T | null> {
  const api = process.env.ONELEDGER_API_URL?.replace(/\/$/, '');
  if (!api) notFound();

  const token = (await cookies()).get('oneledger_session')?.value;
  if (!token) redirect('/login');

  let response: Response;
  try {
    response = await fetch(api + path, {
      headers: { Authorization: `Bearer ${token}` },
      cache: 'no-store',
      signal: AbortSignal.timeout(12000),
    });
  } catch {
    return null;
  }

  if (response.status === 401) redirect('/login');
  if (response.status === 403) notFound();
  if (!response.ok) return null;
  return response.json() as Promise<T>;
}
