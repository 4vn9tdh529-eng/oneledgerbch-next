import Link from 'next/link';
import { notFound } from 'next/navigation';
import { readAccounting, type CorporateAccount, type MappingTier } from '../../../lib/accounting';
import { requireAdmin } from '../../../lib/permissions';
import MappingWorkspace from './mapping-workspace';

const tiers = ['1', '2', '3', '4'];

export default async function Mapping({ searchParams }: { searchParams: Promise<{ tier?: string | string[] }> }) {
  await requireAdmin();
  const { tier = '1' } = await searchParams;
  if (typeof tier !== 'string' || !tiers.includes(tier)) notFound();

  const [result, accounts] = await Promise.all([
    readAccounting<MappingTier>(`/api/v1/admin/erp-mappings/${Number(tier)}`),
    readAccounting<CorporateAccount[]>('/api/v1/accounting/corporate-accounts'),
  ]);
  return <>
    <div className="heading-line"><h1>ERP Mapping</h1></div>
    <nav className="accounting-tiers" aria-label="ERP tiers">
      {tiers.map(item => <Link key={item} className={item === tier ? 'btn primary' : 'btn'}
        aria-current={item === tier ? 'page' : undefined} href={`/erp-mapping?tier=${item}`}>Tier {item}</Link>)}
    </nav>
    {result ? <MappingWorkspace key={tier} tier={tier} result={result} accounts={accounts} />
      : <p className="warning" role="alert">ERP mappings are temporarily unavailable.</p>}
  </>;
}
