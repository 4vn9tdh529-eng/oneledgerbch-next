'use client';

import { useRouter } from 'next/navigation';
import { useState, useTransition, type FormEvent } from 'react';
import type { CorporateAccount, ErpMapping, MappingHistoryEvent, MappingTier } from '../../../lib/accounting';
import styles from './mapping-workspace.module.css';

const historyActions = {
  create: 'Created',
  approve_legacy: 'Approved pending mapping',
  replace: 'Replaced destination',
};

type Editor = {
  sourceCode: string;
  original: ErpMapping | null;
  corporateCode: string;
  confirmed: boolean;
};

export default function MappingWorkspace({ tier, result, accounts }: {
  tier: string;
  result: MappingTier;
  accounts: CorporateAccount[] | null;
}) {
  const router = useRouter();
  const [search, setSearch] = useState('');
  const [statusFilter, setStatusFilter] = useState('all');
  const [editor, setEditor] = useState<Editor | null>(null);
  const [accountSearch, setAccountSearch] = useState('');
  const [busy, setBusy] = useState(false);
  const [notice, setNotice] = useState('');
  const [error, setError] = useState('');
  const [history, setHistory] = useState<{ source: string; events?: MappingHistoryEvent[]; error?: string } | null>(null);
  const [historyBusy, setHistoryBusy] = useState(false);
  const [refreshing, startRefresh] = useTransition();

  const query = search.trim().toLowerCase();
  const rows = result.mappings.filter(row =>
    (statusFilter === 'all' || statusFilter === (row.revision ? 'approved' : 'pending')) &&
    [row.source_code, row.corporate_code, row.account_name].some(value => value?.toLowerCase().includes(query)),
  );
  const unmapped = search.trim() && (statusFilter === 'unmapped' || (statusFilter === 'all' && rows.length === 0)) &&
    !result.mappings.some(row => row.source_code === search);
  const activeAccounts = (accounts ?? []).filter(account => account.active);
  const pickerQuery = accountSearch.trim().toLowerCase();
  const destination = activeAccounts.find(account => account.account_code === editor?.corporateCode);
  const pickerOptions = activeAccounts.filter(account => account === destination ||
    [account.account_code, account.account_name].some(value => value?.toLowerCase().includes(pickerQuery)));
  const canEdit = result.approvals_enabled && accounts !== null && !busy && !refreshing && !historyBusy;
  const prefix = `/api/admin/erp-mappings/${tier}`;

  function openEditor(original: ErpMapping | null, sourceCode = original?.source_code ?? '') {
    setAccountSearch('');
    setNotice('');
    setError('');
    setEditor({ sourceCode, original, corporateCode: original?.corporate_code ?? '', confirmed: false });
  }

  async function approve(event: FormEvent) {
    event.preventDefault();
    if (!editor || !destination || !canEdit) return;
    if (!editor.confirmed) {
      setEditor({ ...editor, confirmed: true });
      return;
    }
    setBusy(true);
    setError('');
    try {
      const response = await fetch(`${prefix}/approvals`, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({
          source_code: editor.sourceCode,
          corporate_code: editor.corporateCode,
          expected_revision: editor.original?.revision ?? null,
        }),
      });
      if (response.status === 409) {
        setEditor(null);
        setError('The mapping changed. Review the refreshed row before approving again.');
        startRefresh(() => router.refresh());
        return;
      }
      if (!response.ok) {
        const payload = await response.json();
        setError(typeof payload.detail === 'string' ? payload.detail : 'Approval failed. Check the source code and destination.');
        return;
      }
      const saved = await response.json();
      setNotice(`Approved ${editor.sourceCode} → ${editor.corporateCode} at revision ${saved.revision}.`);
      setEditor(null);
      setStatusFilter('all');
      setSearch(editor.sourceCode);
      if (history?.source === editor.sourceCode) setHistory(null);
      startRefresh(() => router.refresh());
    } catch {
      setError('Could not confirm the approval. Refresh the mapping to check its current revision.');
    } finally {
      setBusy(false);
    }
  }

  async function showHistory(source: string) {
    setHistory({ source });
    setHistoryBusy(true);
    try {
      const params = new URLSearchParams({ source_code: source });
      const response = await fetch(`${prefix}/history?${params}`, { cache: 'no-store' });
      if (!response.ok) throw new Error();
      setHistory({ source, events: await response.json() });
    } catch {
      setHistory({ source, error: 'Revision history is temporarily unavailable.' });
    } finally {
      setHistoryBusy(false);
    }
  }

  return <div className={styles.workspace}>
    {!result.approvals_enabled && <p className="warning">Mapping approvals are currently unavailable.</p>}
    {accounts === null && <p className="warning">Corporate accounts are temporarily unavailable.</p>}
    <div className={styles.controls}>
      <label>Search mappings
        <input type="search" value={search} onChange={event => setSearch(event.target.value)}
          placeholder="Source code, corporate code or name" />
      </label>
      <div className={styles.field}>
        <label htmlFor="mapping-status">Status</label>
        <select id="mapping-status" value={statusFilter} onChange={event => setStatusFilter(event.target.value)}>
          <option value="all">All statuses</option>
          <option value="approved">Approved</option>
          <option value="pending">Pending</option>
          <option value="unmapped">Unmapped</option>
        </select>
      </div>
      <button className="btn primary" disabled={!canEdit} onClick={() => openEditor(null)}>New mapping</button>
    </div>
    {notice && <p role="status">{notice}</p>}
    {error && <p className="warning" role="alert">{error}</p>}
    {editor && <form className={styles.panel} onSubmit={approve}>
      <h2>{editor.original ? 'Edit mapping' : 'New mapping'}</h2>
      {editor.confirmed ? <>
        <p>Approve the mapping for source <strong>{editor.sourceCode}</strong> in Tier {tier}?</p>
        <dl>
          <dt>Current destination</dt><dd>{editor.original ? `${editor.original.corporate_code} ${editor.original.account_name ?? ''}` : 'Unmapped'}</dd>
          <dt>Proposed destination</dt><dd>{destination?.account_code} {destination?.account_name}</dd>
        </dl>
      </> : <div className={styles.controls}>
        <label>Source ERP account
          <input required maxLength={128} readOnly={editor.original !== null} value={editor.sourceCode}
            onChange={event => setEditor({ ...editor, sourceCode: event.target.value })} />
        </label>
        <label>Search corporate accounts
          <input type="search" value={accountSearch} onChange={event => setAccountSearch(event.target.value)}
            placeholder="Code or account name" />
        </label>
        <div className={styles.field}>
          <label htmlFor="mapping-destination">Active corporate account</label>
          <select id="mapping-destination" required value={destination?.account_code ?? ''} onChange={event => setEditor({ ...editor, corporateCode: event.target.value })}>
            <option value="">Select an account</option>
            {pickerOptions.map(account => <option key={account.account_code} value={account.account_code}>
              {account.account_code} — {account.account_name}
            </option>)}
          </select>
        </div>
      </div>}
      <div className={styles.controls}>
        <button className="btn primary" disabled={!canEdit || !destination ||
          (Boolean(editor.original?.revision) && editor.original?.corporate_code === editor.corporateCode)}>
          {editor.confirmed ? (busy ? 'Approving…' : 'Approve mapping') : 'Review approval'}
        </button>
        {editor.confirmed && <button type="button" className="btn" disabled={busy}
          onClick={() => setEditor({ ...editor, confirmed: false })}>Back</button>}
        <button type="button" className="btn" disabled={busy} onClick={() => { setEditor(null); setError(''); }}>Cancel</button>
      </div>
    </form>}
    {statusFilter === 'unmapped' && !search.trim() && <p>Enter an exact source account code to check whether it is mapped.</p>}
    <div className="panel table-scroll">
      <table className="ledger-table">
        <thead><tr>
          <th scope="col">Source ERP account</th><th scope="col">Corporate account</th>
          <th scope="col">Status</th><th scope="col">Revision</th><th scope="col">Actions</th>
        </tr></thead>
        <tbody>
          {rows.map(row => <tr key={row.source_code}>
            <td className="code">{row.source_code}</td><td>{row.corporate_code} {row.account_name}</td>
            <td><span className={row.revision ? styles.approved : styles.pending}>{row.revision ? 'Approved' : 'Pending'}</span></td>
            <td>{row.revision}</td>
            <td><div className={styles.controls}>
              <button className="btn" disabled={!canEdit} onClick={() => openEditor(row)}>{row.revision ? 'Edit' : 'Review'}</button>
              <button className="btn" disabled={!row.revision || historyBusy || busy} onClick={() => showHistory(row.source_code)}>History</button>
            </div></td>
          </tr>)}
          {unmapped && <tr>
            <td className="code">{search}</td><td>—</td><td>Unmapped</td><td>—</td><td>
              <button className="btn" disabled={!canEdit} onClick={() => openEditor(null, search)}>Create mapping</button>
            </td>
          </tr>}
        </tbody>
      </table>
      {rows.length === 0 && !unmapped && (statusFilter !== 'unmapped' || search.trim()) &&
        <p className="empty">No mappings match this view.</p>}
    </div>
    {history && <section className={styles.panel} aria-label="Revision history">
      <div className={styles.controls}><h2>Revision history for {history.source}</h2>
        <button className="btn" disabled={historyBusy} onClick={() => setHistory(null)}>Close history</button>
      </div>
      {historyBusy && <p role="status">Loading history…</p>}
      {history.error && <p className="warning" role="alert">{history.error}</p>}
      {history.events?.length === 0 && <p>No approval history.</p>}
      {history.events?.map(item => <div key={item.revision} className={styles.event}>
        <strong>Revision {item.revision} · {historyActions[item.action]}</strong>
        <p>{item.before_state?.corporate_code ?? 'Unmapped'} → {item.after_state.corporate_code}</p>
        <p className="muted">{item.actor} · <time dateTime={item.occurred_at}>{new Date(item.occurred_at).toLocaleString()}</time></p>
      </div>)}
    </section>}
  </div>;
}
