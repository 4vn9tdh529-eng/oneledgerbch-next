'use client';

import { useMemo, useState } from 'react';

type Column = { label: string; code?: boolean };
type Filter = { column: number; label: string };
type Row = { id: string; cells: string[] };

export default function AccountingTable({ columns, rows, filters = [], emptyMessage }: {
  columns: Column[];
  rows: Row[];
  filters?: Filter[];
  emptyMessage: string;
}) {
  const [search, setSearch] = useState('');
  const [selected, setSelected] = useState<Record<number, string>>({});
  const [sort, setSort] = useState({ column: 0, direction: 1 });
  const options = useMemo(() => filters.map(({ column }) =>
    [...new Set(rows.map(row => row.cells[column]))].sort()), [filters, rows]);
  const visibleRows = useMemo(() => {
    const term = search.trim().toLowerCase();
    return rows.filter(row =>
      row.cells.some(cell => cell.toLowerCase().includes(term)) &&
      filters.every(({ column }) => !selected[column] || row.cells[column] === selected[column])
    ).sort((a, b) => sort.direction * a.cells[sort.column].localeCompare(b.cells[sort.column]));
  }, [filters, rows, search, selected, sort]);

  return <section className="panel" aria-label="Accounting records">
    {rows.length > 0 && <div className="accounting-controls">
      <label>Search<input type="search" value={search} onChange={event => setSearch(event.target.value)} /></label>
      {filters.map(({ column, label }, index) => <label key={column}>{label}
        <select value={selected[column] ?? ''} onChange={event => setSelected({ ...selected, [column]: event.target.value })}>
          <option value="">All</option>
          {options[index].map(option => <option key={option}>{option}</option>)}
        </select>
      </label>)}
      <span className="muted" role="status">{visibleRows.length} of {rows.length} records</span>
    </div>}
    <div className="table-scroll">
      <table className="ledger-table">
        <thead><tr>{columns.map(({ label }, column) =>
          <th key={label} scope="col" aria-sort={sort.column === column ? (sort.direction === 1 ? 'ascending' : 'descending') : undefined}>
            {rows.length > 0 ? <button type="button" className="accounting-sort" onClick={() =>
              setSort({ column, direction: sort.column === column ? -sort.direction : 1 })}>
              {label}{sort.column === column && <span aria-hidden="true"> {sort.direction === 1 ? '↑' : '↓'}</span>}
            </button> : label}
          </th>)}</tr></thead>
        <tbody>{visibleRows.map(row => <tr key={row.id}>{row.cells.map((cell, index) =>
          <td key={columns[index].label} className={columns[index].code ? 'code' : undefined}>{cell}</td>
        )}</tr>)}</tbody>
      </table>
    </div>
    {!visibleRows.length && <p className="empty">{rows.length ? 'No records match your search and filters.' : emptyMessage}</p>}
  </section>;
}
