# Phase 5 — live schema inspection and compatibility decisions

Read-only inspection of OneLedger's connected Supabase PostgreSQL 17 project on 2026-12-07. No database mutation, migration, role provisioning, backup restore, or deployment performed. See PHASE5_SCHEMA_SNAPSHOT.json for selected accounting catalog metadata, not a restorable backup. Full owner/schema/grant capture and isolated restore remain required before approving a migration.

## Verified baseline

- 51 registry rows (50 operating subsidiaries plus HQ in prior verified registry), 44 corporate accounts, 176 approved mappings (44 each tier), 176 mapping audit events.
- 4 journal batches: 2 posted, 2 soft-deleted drafts. All have lines from a single entity; no empty batches.
- 8 journal lines, 10 journal audit events, 4 posted transactions, 4 ledger links; no period locks or import batches/lines.
- No orphan ledger-to-transaction or journal-audit-to-batch references found. All 8 journal lines use known corporate codes and known subsidiaries; all 8 lack a source code. All 4 posted transactions lack a source code, none are intercompany or have sub-cent amounts. Preserve legacy nulls and never fabricate local codes.
- The current restricted API role has no journal/ledger table reads or writes; reference tables are read-only. RLS is enabled on inspected core tables and no table-level SELECT/INSERT/UPDATE/DELETE grants were observed for anon, authenticated or service_role on those tables. Existing employee functions rely on column grants, not all of which are represented by table-level checks. All four OneLedger runtime/group roles inspected lack elevated superuser, create-role/database and bypass-RLS attributes.

## Schema compatibility

| Existing table | Observed structure | Proposed Phase 5 direction |
| --- | --- | --- |
| journal_batches | identity integer batch_id; posting_month text; status CHECK draft/posted; creator/modifier/poster timestamps and soft-delete fields | Reuse; add explicit posting entity/date, revision, submission/review metadata and lifecycle states for new workflow. Prefer additive nullable columns for legacy rows and guarded constraints for new rows. |
| journal_lines | identity integer line_id, batch FK; subsidiary/account text, debit/credit text, notes/date/transaction ID, intercompany_flag, nullable source_account_code | Reuse; retain stored string codes, exact canonical decimal strings, source mapping revision and counterparty; validate amounts before persistence and again before posting. |
| transactions | identity integer record_id; subsidiary FK; numeric debit/credit with one positive side; account, source account, date, posting month, batch origin/number, user and poster | Reuse as immutable ledger; new posted lines must have fixed-cent values, batch lineage, frozen mapping snapshot and counterparty. Do not change legacy numeric values or nulls. |
| ledger_links | composite PK source_type/source_batch_id/line_id; transaction_record_id | Reuse; write link in same atomic transaction as posted ledger row. Check cross-table referential invariants before adding any FK or uniqueness constraints. |
| journal_audit | identity event_id; batch ID, actor, action, text timestamp | Preserve existing audit; add structured revision, decision/comment, before/after snapshot through additive audit metadata or a private append-only extension. |
| period_locks | posting_month text PK, locked_by/at | Global monthly lock table; propose absence means open, canonical YYYY-MM, serialize lock/post operations on same key (or table lock initially). Must prevent races when no lock row exists. |
| corporate_accounts | string PK; category CHECK Assets/Liabilities/Equity/Revenue/Expenses; normal_balance CHECK Debit/Credit; active integer 0/1 | Reuse. Admin-only audited create/update/deactivate; preserve identity, prevent silent historical reclassification. |
| tier_account_mappings | composite tier/source key, corporate FK, revision and approval metadata | Reuse existing approval function; approved only, active destinations, resolve tier from registry, lock source mapping and destination when posting. |

No non-internal triggers on inspected core journal/ledger tables; current RLS and grants are the existing runtime barrier. New write pathways require explicit transactional state and immutability enforcement; never grant direct table mutation to browser roles.

## Intercompany review

Current chart has 10600 Intercompany Receivables and 20600 Intercompany Payables, both active, with two approved source mappings per tier. These are proposed initial controlled account classifications, not a complete definition of intercompany activity. Other accounts (e.g. revenue or expense) may participate in intercompany journals; explicit validated counterparty/flag and transaction-level review must cover those cases too. Extend the initial pure helper before integration so counterparty classification cannot be bypassed or ordinary supporting lines incorrectly rejected. Confirm reviewer policy (admin or authorized HQ accountant, different from creator/submitter and material editor), review snapshot scope, and multi-entity policy. Preserve old intercompany flags; existing records are not evidence of historical review approval.

## Implementation and rollout gates

- Build scoped read-only account catalog and entity selection using existing reference permissions first. Do not expose corporate codes or unrelated entities to subsidiary-only users. Keep authoritative validation server-side.
- Prepare additive schema migration, restricted function roles, and operational rollback on isolated database only. No full schema-only dump or isolated PostgreSQL restore has been completed in this turn.
- Require transaction locks for permissions, source mapping, account state, period and batch revisions; single idempotent posting transaction for rows, links, state and audit. Include rollback and concurrency tests.
- Draft deletion must remain soft and audited; legacy batches stay readable with no forced transition or invented approvals.
- Re-run prior acceptance tests and verify complete backup/restore before any live migration; separate user approval required for migration, new paid resources or Alpha 2 deployment.
