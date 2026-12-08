# Phase 6 — CSV import and validation

Status: started in parallel with Phase 5 acceptance. No live migration, deployment or posting. User confirmed there is no required pre-existing CSV. Adopt OneLedger Format v1 in PHASE6_CSV_FORMAT.md, aligned with the journal worksheet.

## Initial implementation

backend/app/import_validation.py is an offline pure validator. Uses UTF-8 CSV with optional BOM, strict columns, exact integer cents, preserves original fields and source line numbers, approved mapping revisions supplied by trusted server code, individual transaction balancing, single entity/month, counterparty issues, and SHA-256 file fingerprint. Limits 2 MB / 5,000 rows are proposed demo limits. Malformed structure rejects whole file; structurally valid rows with accounting issues remain in the returned preview. Passing validation is NOT authorization or approval to post. Tests use synthetic data. Ten isolated tests executed using Python 3.13.5, passed.

## Next implementation

1. Use the canonical OneLedger Format v1 template and document grouping semantics. No source employee field is needed; authenticated uploader is recorded by the server.
2. Add bounded authenticated upload/preview and validate entity against session and registry, derive ERP tier and load mappings server-side. Never accept trusted mapping, actor, tier, or review state from browser. HQ ERP import still uses originating entity's source codes.
3. Reuse existing import_batches and import_lines. Schema snapshot shows UNIQUE(subsidiary_id,file_sha256), batch FK and source line columns. Add private immutable raw payload/issue history and revision metadata only after schema rehearsal. Allow owner to see stage status; admin exception queue with existing mapping approval flow. No direct browser DB access. Duplicate hash alone insufficient for reordered/reformatted files; enforce stable entity + source transaction identity and overlap detection before posting. Do not deduplicate equal amount lines blindly.
4. Separate unmapped account exception (admin approval via existing ERP mapping) from malformed data correction (uploader fixes original export and resubmits). Revalidate against mapping revisions and account status; show original local code to local employee, corporate code to HQ/admin. No posting while any exception is unresolved.
5. Require independent intercompany review of each flagged transaction. A single upload can contain many transactions; per-transaction balance and counterparty grouping required. Import workflow must reuse verified Phase 5 atomic posting invariants and preserve import batch/source-line/ledger link provenance. Do not bypass review or post partial files by default. Decide whether import posting stages journal batches or uses a dedicated atomic function after Phase 5 rehearsal; do not enable import posting before Phase 5 sign-off.
6. Build import UI in Journal Entries and add Review Center exception views. Test format, scope, duplicate and overlapping files, row counts/totals, approval, remap/closed-period handling and forced rollback. Keep GL/TB/financial statements as separately tracked Phases 7–9.
