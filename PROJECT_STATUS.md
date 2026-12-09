# OneLedger project status

## Version 1.0 release — 2026-12-08
- Project owner accepted the dashboard and authorized closing Phase 12 for the ACCT 362 assignment and releasing Version 1.0. The scope is an academic accounting system, not a certified consolidation engine. Version 1.0 removes obsolete demo and beta labels from the user-facing workspace and updates application version identifiers. No accounting, authorization or database logic changes.
- Beta 1 production at d549ee8: all three Phase 10 migrations applied after the owner confirmed a fresh isolated backup restore. Before/after full-ledger fingerprints matched; 38,923 ledger records preserved, including 38,917 synthetic seed records. Debits and credits each $1,202,256,184.63. Zero group-entity postings; adjustment table initially empty. Combined and adjusted December 2025 reports returned zero integrity errors; private table access denied and reporting grants verified. Both production builds and public health/login/anonymous denial checks passed. Earlier isolated 108-test result predates the final dashboard changes; authenticated live role/adjustment acceptance and independent dashboard figure reconciliation were not rerun. User accepted the dashboard and waived further release gating. Group reporting remains provisional; ownership/acquisition/NCI and automatic internal cash-flow adjustments are not implemented.
- Release branch `version-1.0` preserves Beta 1 and Alpha 2 for rollback. Automatic production domain assignment is disabled; promote reviewed builds explicitly. The release commit requires successful production builds and public smoke checks before promotion.

## Beta 1 functional dashboard source candidate — 2026-12-08
- Builds on dc1fb8b and its verified Phase 11 accessibility fixes. Live scoped YTD figures, monthly chart, report links, actual recent activity, action center and corporate close indicators. Read-only API reuses existing financial statement data and gates; no new migration. Default latest available posted month; current reads and provisional reporting disclosed. Local verification pending. No live changes or intentional deployment. See PHASE11_PLAN.md.

## Beta 1 local release candidate — 2026-12-08
- Phase 11 local acceptance passed on the isolated Beta 1 worktree following compact navigation and Review Center accessibility corrections. All 108 backend tests passed with zero failures or skips. TypeScript, production build and desktop Chrome passed. Reconciled 26 statement workbooks and verified all 38,917 original seed rows. See [Phase 11 acceptance](PHASE11_PLAN.md#beta-1-acceptance-rehearsal) for exact coverage, measurements and limitations. The local candidate awaits release approval.

## Beta 1 Phase 11 source candidate — 2026-12-08
- Built on verified Phase 10 lineage correction c4bb1ab. Role-aware dashboard and navigation, scoped statement entity selector, stale-report protection, exact batch/account links, legacy demo route retirement, Review Center tabs, compact layout and reduced redundant count polling. No accounting schema changes. See PHASE11_PLAN.md for test gates. Local verification pending; no new pass count claimed. No live changes or deliberate deployment. Phase 10 reporting limitations retained.

## Beta 1 Phase 10 local verification — 2026-12-08
- Verified reconciliation, elimination approval and adjusted group reporting on PostgreSQL 17 restores of the previous Beta database. Corrected exact-source lineage validation and added a regression. All 108 backend tests passed with zero failures or skips, along with TypeScript, the production build and desktop Chrome. All 38,917 original synthetic ledger rows were preserved. The [Phase 10 rehearsal](PHASE10_PLAN.md#consolidated-local-rehearsal-on-december-8-2026) records the backup, workbook and rollback results and the Safari limitation.

## Beta 1 Phase 10 source candidate — 2026-12-08
- Third increment adds independently reviewed group elimination journals, reciprocal movement suggestions, manual noncash adjustment and reversal workflows, and before/after approved adjustment group worksheets with exports and drill-down. Corrects prior TypeScript reconciliation route typing. See PHASE10_PLAN.md for precise supported scope and test gates. Group reporting remains provisional: no ownership schedule, acquisition/NCI data, automatic internal cash-flow adjustments or certification. No live SQL or intentional deployment performed. Git integration may trigger preview builds; previous preview errors did not replace Alpha 2.
- Await combined local verification of the second and third increments; no new test passes claimed. Fresh live backup required before any live migration.

## Beta 1 combined-reporting rehearsal — 2026-12-08
- User supplied Codex results at 18f5799: separate worktree, reconstructed seed backup restored (183,024 rows, 14 sequences), all 612 source controls matched. All 102 backend tests passed, TypeScript/build/Chrome passed, 703 cells and 13 XLSX exports reconciled. Median SQL 254 ms aggregate, 186 ms detail; Safari remote automation blocked. No live migration/deployment. This is a reported local reconstruction, not a fresh verified backup of live Supabase.
- New candidate: read-only reciprocal balance reconciliation with source evidence and exceptions. No automatic confirmed matches, elimination entries, or final consolidated reports yet. See Phase 10 plan. Isolated verification pending.

## Beta 1 candidate — 2026-12-08
- User reports Alpha 2 deployed and working. Read-only live database checks confirmed the synthetic 2025 import: 38,917 posted lines, 15,809 balanced source transactions, 612 posted batches, 51 posting entities, zero intercompany seed lines and $1,202,230,464.63 per side; database approximately 120 MiB. 2026 deferred. Full statement-by-statement reconciliation pending.
- Beta branch preserves Alpha 2. Manual journal browser-only Save Local Copy and Clear Local Copy removed; prior copies can be recovered with explicit consent and are removed only after confirmed database save. Persistent save/post controls unchanged.
- Phase 10 first increment provides feature-gated combined reporting before eliminations, not completed consolidation. See PHASE10_PLAN.md. Candidate source only; local regression, backup/restore, SQL and browser verification pending. No live changes authorized.

## Alpha 2 combined final implementation — 2026-12-08
- Preserved the 92-test rehearsal fixes and integrated `9c406dc` locally. The combined universal batch numbering and Phase 9 rehearsal passed 100 backend tests with zero skips, TypeScript, production build and desktop Chrome. Local UAT was backed up and restarted with all 568 existing records preserved. See [Universal batch numbering](UNIVERSAL_BATCH_NUMBERS_PLAN.md) and [Phase 9](PHASE9_PLAN.md) for detailed verification and the Safari limitation. Alpha 2 is ready for user UAT.

## Alpha 2 journal workspace UAT refinements — 2026-12-08
- User reported Phase 5/6/7/8 isolated regression passed (89 tests, 122 posted lines, $98.54 debit/credit movement and $91.89 TB per side); local fixes must be reconciled, not discarded. New source candidate reorganizes CSV and journal workspaces per UAT feedback; see JOURNAL_WORKSPACE_PLAN.md and additive migration. Pending new regression and user acceptance. No production changes.

## Alpha 2 refinement — 2026-12-08
- User accepted Phase 5 on roadmap; line-specific vendor change pending isolated verification. Phases 7–8 verified before latest line-specific change. Phase 6 expanded candidate includes partial group processing, unified review count, history pagination, HQ, posted source drill-down and reversals; pending rehearsal. See PHASE6_PLAN.md.
- Phase 10 UI refinement (user request): clean up clickable financial amounts, journal/batch references, account codes and drill-down navigation; consistent hover and keyboard focus styling. Preserve accounting controls. Functional posted CSV source drill-down is coded in Phase 6; clean styling and manual journal drill-down remain Phase 10 refinements.


## Alpha 1 hosted closeout / Alpha 2 preparation — 2026-12-07

- Vercel production records checked directly: frontend and backend both READY at alpha-1 commit 8d43a20. Frontend build and TypeScript passed in prior deployment logs; original public domain is https://oneledgerbch.vercel.app. User confirmed updated site looks good. Nine obsolete duplicate demo pages were removed from Git; backend and database were untouched by that correction.
- Prior Codex report confirmed live shared rate limiter after verified backup restore: eight admitted username attempts, 40 admitted IP attempts across processes; 25 backend tests passed; all 176 mappings and matching audits preserved. These are reported prior local/DB results, not newly executed hosted tests.
- Current independent HTTP probes could not resolve/reach deployment hosts from available execution tools. Actual hosted sign-in, employee approval, role checks, cookie behavior, rate limit and 176 mapping/history checks remain pending. No credentials requested, no production writes made, no protection bypass created.
- Local workspace not accessible to ChatGPT; prior notes indicate the app folder lacked Git metadata, so do not blindly run git pull there. Remote alpha-1 verified at 8d43a20. Preserve local uncommitted work if later synchronizing.
- Phase 5 plan is in PHASE5_PLAN.md. Full schema absent from repository; PHASE5_SCHEMA_INVENTORY.sql is proposed read-only catalog inspection, not a migration. No live database access or schema changes performed. Plan prepared; user subsequently authorized Alpha 2 branch publication and initial implementation, but not deployment or live migration.
- Earlier readiness and deployment paragraphs below describe historical states and are superseded by this dated closeout.

## Current state

**Phase 4 is complete.** The live migration, restricted writer, and academic seed passed verification. Alpha 1 is deployed; Phase 5 planning is underway. Hosted workflow acceptance and schema compatibility are outstanding.

| Environment | Verified state |
| --- | --- |
| Local Next.js and FastAPI | Authentication, administrator employee requests and approvals, recovery workflows, and role and entity checks are implemented. The live Subsidiary Registry loads 50 operating subsidiaries plus Corporate HQ. The live Corporate Chart of Accounts loads 44 accounts. ERP Mapping has four interactive tier views. Approval and history use the isolated database in the Phase 4 preview. Journal Entries, Trial Balance, and General Ledger still use local or demo data. |
| Live Supabase | The reviewed Phase 3 security migration is applied. RLS is enabled on the 23 application tables and direct public-schema grants for anon, authenticated, and service_role were revoked. The same zero-row publishable-key probes for users, transactions, and subsidiaries changed from HTTP 200 to HTTP 401. All application table row counts matched the verified backup. |
| Local FastAPI database identity | FastAPI was cut over to the non-elevated oneledger_fastapi login, which inherits oneledger_api. The session signing secret was preserved. The restricted login reads reference data and supports existing account-management queries. Raw ledger access and mapping writes are denied. |
| Vercel | Both Alpha 1 production deployments are READY at 8d43a20; user confirmed the updated site loads. See dated closeout for outstanding hosted checks. |
| Streamlit | Retired. Compatibility with its direct Supabase access is no longer required. Preserve the old application, repository, and data. |

### Phase 3 migration and recovery

- PHASE3A2_PART2A_SECURITY_PROPOSED.sql is the exact Phase 3 hardening SQL already applied to live Supabase. Do not rerun it. The filename retains the old roadmap label.
- PHASE3A2_PART2A_SECURITY_VERIFY.sql contains the read-only grant and role checks. PHASE3A2_PART2A_SECURITY_ROLLBACK_PROPOSED.sql is the tested permission rollback. Use it only with approval. For a connection regression, review switching the backend database URL before restoring broad Data API grants.
- The pre-migration logical backup is under ~/Library/Application Support/OneLedger Backups/pre-part2a-20261204T003839Z. It is owner-only on the FileVault-protected disk and outside the project. Checksums passed. A socket-only PostgreSQL rehearsal restored and matched 23 tables, 199 rows, 14 sequences, and application grants. The archive includes password-free database role definitions. RECOVERY.txt documents the restoration steps and limitations. Supabase-managed Auth, Storage, and project secrets are outside this application backup.
- At Phase 3 close, live Supabase had no Phase 4 schema. No employee account or accounting record was changed during the Phase 3 security migration.

## Phase 4 ERP mapping

- The administrator workspace searches and filters the four tiers, checks exact source codes for unmapped status, and previews the current and proposed destinations before approval. The picker searches active corporate account codes and names. Pending mappings are visible at revision zero. Creating or editing a mapping starts a confirmation flow. Approval commits the mapping and creates a revision history event together.
- FastAPI owns authorization and takes the actor from the validated session. The existing database login reads mappings. The separate backend-only writer invokes the approval function and reads private history. The writer has no direct mapping or audit write grants. The function checks administrator status, locks the destination and existing mapping, and rejects conflicting revisions.
- Mapping approvals leave posted ledger records intact. Isolated tests compared complete posted rows before and after remapping, including a legacy row with a missing source code. Live posting and reporting are later roadmap items.
- `PHASE3A2_PART2_PROPOSED.sql` is the SQL applied for Phase 4. `PHASE4_LIVE_COMPATIBILITY.sql` ran read-only against Supabase PostgreSQL 17.11 with the restricted FastAPI login. It verified the tier/source primary key, destination foreign key, column types, non-forced RLS and ownership by `postgres`, gateway restrictions, runtime mapping read-only grants, and unused Phase 4 role and schema names. All four live tiers had zero mappings before the seed. No non-internal mapping triggers or unmapped-account queue were present.
- The socket-only PostgreSQL 17 rehearsal used a schema-only restore of the verified Phase 3 backup and synthetic records. All 20 backend tests passed, including session permissions, concurrent creates, stale revisions, inactive accounts, atomic rollback for failed audit inserts, history, and posted-row stability. The frontend production build and TypeScript check passed. Chrome exercised all four tiers, pending approval, unmapped lookup, creation, replacement, destination search, revision history, role restrictions, and same-origin enforcement through the compiled application.

### Isolated preview

The temporary loopback preview is at http://127.0.0.1:3005/erp-mapping. Sign in as `phase4admin` with the fixture-only password `oneledger-phase4-fixture-only`. Try Tier 1 and review an existing row or search an exact unused source code under Unmapped to create a mapping. The preview writes to synthetic data in a socket-only local database.

### Academic seed

A read-only inspection confirmed 44 active corporate accounts and no populated ERP source codes in the mapping table, journal lines, imports, or posted transactions. The reviewed seed manifest is `backend/scripts/erp_mapping_seed.csv`. It uses the ERP profiles from the Subsidiary Registry.

| Tier | ERP profile | Demonstration convention | Cash example |
| --- | --- | --- | --- |
| 1 | Enterprise Core | Company segment and six-digit natural account | `00-101000` |
| 2 | Mid-Market Core | Four-digit chart with gaps for additions | `1010` |
| 3 | Legacy and Small-Scale Core | Fixed-width numeric account with leading zeros | `010010` |
| 4 | Home-Grown & Obsolete Core | Category mnemonic and sequence | `AST001` |

The isolated preview has 44 seeded approvals and 44 matching creation audit events per tier. A repeat apply recorded zero approvals. The pre-existing fixture approval kept its corporate destination and revision. Seed planner tests passed for coverage, reruns, existing pending and approved codes, collisions, and inactive destinations.

From `backend/`, preview through the approved FastAPI origin with an existing administrator:

    python scripts/seed_erp_mappings.py --api-url http://127.0.0.1:8000 --username ADMIN

The script prompts for the administrator password. After explicit live authorization, migration, and writer configuration, review the preview output and add `--apply` to approve the planned mappings. Existing approved tier/account pairs are skipped. An existing pending source is reused when the selection is unambiguous. The script stops on a source collision or missing destination and verifies coverage afterward. Each write uses the regular approval endpoint and its audit transaction. Rerunning after an interruption skips approvals already recorded.

### Live verification and acceptance

- The verified backup is `~/Library/Application Support/OneLedger Backups/pre-phase4-20261204T011801Z`. The socket-only restore matched 23 tables, 199 rows, 14 sequences, schema, RLS, and effective grants. Restored implicit owner defaults were compared with equivalent explicit owner grants. The read-only live seed preview found 176 creates, 44 per tier.
- After migration, all 22 non-mapping tables matched the backup by row content, all 14 sequence states matched, and the mapping and audit tables were empty. The writer connected over certificate-verified TLS with function execution and private audit reads. Direct mapping and ledger access and audit writes were denied.
- All 24 backend tests passed, including the socket-only migration and rollback rehearsal. The Next.js production build and TypeScript check passed.
- Live local app: https://127.0.0.1:3445/erp-mapping. Sign in with an existing OneLedger administrator. Switch through the four tiers, search for cash, open its revision history, and refresh. The isolated preview on port 3005 accepts fixture edits without affecting the live demonstration.

- Live verification passed with 44 approved mappings per tier, 176 approved mappings overall, and 176 matching creation audit events. All 22 pre-existing non-mapping tables matched the verified backup by row content, and all 14 sequence states matched.
- The browser check confirmed 44 approved mappings on each tier after refresh and opened matching revision history. The live permission probes and isolated API suite confirmed the administrator approval boundary.

### Live rollout and rollback

1. With explicit approval, capture and verify a fresh application backup and repeat `PHASE4_LIVE_COMPATIBILITY.sql`. Apply `PHASE3A2_PART2_PROPOSED.sql` as the reviewed `postgres` owner and check its commit, revision defaults, function and audit grants, and preserved Phase 3 access.
2. Provision a dedicated restricted login inheriting only `oneledger_mapping_executor` for feature access. Configure `ONELEDGER_MAPPING_DATABASE_URL` privately in FastAPI. Verify the general login has mapping reads only and the writer can execute approval and read audit history with no direct table writes. Confirm the three Data API roles still have no application access. Preview and run the separately authorized academic seed using an existing administrator. Verify 44 approved corporate destinations per tier. The regular administrator workflow remains available for later changes.
3. To roll back approval access, stop and drain approval traffic, then run `PHASE4_ERP_MAPPING_ROLLBACK.sql` as the owner. It revokes execution from the writer group and keeps the mappings, revisions, and before-and-after audit records. Restart with the writer configured for history reads if needed. Verify the approval UI is disabled and the API denies writes while existing mappings and history remain readable. A separately approved re-enable can restore only the function execution grant to the same group. A failure before migration commit is handled by PostgreSQL transaction rollback.

To repeat the automated rehearsal, point `ONELEDGER_MAPPING_REHEARSAL_URL` at a fresh local socket-only database named `oneledger_phase4` restored with the Phase 3 schema and grants, with a `phase4_reader` login inheriting `oneledger_api`. Run the backend test suite from `backend/`. The test seeds the records, applies the migration, and verifies the operational rollback. Without the rehearsal URL, the regular suite skips this database test.

## Alpha 1 release readiness

- The local release candidate passed all 24 backend tests, including the isolated migration rehearsal, and both the default Next.js production build from a clean npm install and the Webpack production build. TypeScript passed and npm audit reported zero frontend runtime advisories. Chrome over local HTTPS passed account request, administrator approval, secure session cookies, role restrictions, logout, and persistent ERP history. The browser smoke test used isolated records. The live-backed local application separately confirmed all 176 approvals and matching audits.
- The two local Supabase logins were verified with certificate validation and narrow grants. The general login reads mappings and the separate writer executes approvals and reads private history. Neither login has direct mapping writes or ledger access.
- The application folder lacks Git metadata. A disposable checkout of GitHub main at `c0c34e4` was used to review the staged release candidate and available history. The checks found no local credential matches or tracked secret files. The two environment examples contain placeholders. Release branch `alpha-1` was pushed to GitHub at `9eaae97` after the checks passed. Render and Vercel setup require the account dashboards.
- The public Vercel site has trusted TLS and returns HTTP 200 for the demo dashboard. The Alpha login and employee API routes returned HTTP 404. Hosted FastAPI reachability, its effective database login, and the hosting dashboards' production settings still need verification. The local preview on port 3445 uses a self-signed development certificate.
- After publication is authorized, use a dedicated Alpha release branch and a separate local development branch and database for later phases. Configure a hosted HTTPS FastAPI service with `ONELEDGER_DATABASE_URL`, `ONELEDGER_MAPPING_DATABASE_URL`, and `ONELEDGER_SESSION_SECRET`. Use a certificate path available on the hosting platform. Configure Vercel with the `frontend/` project root and server-only `ONELEDGER_API_URL`. Verify the hosted integration in a preview before promotion and distributing the URL. Exercise approved and pending accounts, role restrictions, secure cookies, and all four ERP tiers from the hosted frontend.

### Alpha 1 Vercel backend candidate

Render setup was stopped at payment verification. The existing `alpha-1` branch is published at `9eaae97`. The Vercel backend and shared throttling changes are ready for the Alpha 1 release branch.

- Create a second project in the existing Vercel Hobby workspace from `alpha-1`, with `backend` as its root and the FastAPI preset. Vercel detects `app/main.py` and installs `requirements.txt`. The configuration selects Python 3.14, `iad1`, a 30-second function limit, and the existing public Supabase CA certificate. Leave build and startup overrides empty.
- Set backend Production variables `ONELEDGER_DATABASE_URL` and `ONELEDGER_MAPPING_DATABASE_URL` with the same restricted roles on the Supabase transaction pooler's port 6543. Retain `sslmode=verify-full` and omit the workstation's `sslrootcert` parameter. Set a fresh `ONELEDGER_SESSION_SECRET`. Keep Vercel system environment variables exposed so the lifespan startup verifies both roles and loads the bundled CA. The database client disables prepared statements and closes each connection after its transaction.
- The local Vercel startup path connected read-only to the live transaction pooler using the bundled CA and verified both restricted roles, all 44 approvals per tier, and mapping history. The isolated test suite passed all 24 tests, including approval and audit rollback.
- After backend verification, set the frontend's server-only `ONELEDGER_API_URL` to the backend project’s HTTPS production alias. With Standard Protection on both projects, use the frontend production alias for group access and keep OneLedger sign-in and approval enabled. Verify the two aliases from a signed-out browser. Hosted sign-in, account approval, and mapping write/read checks remain pending.
- `ALPHA1_SHARED_RATE_LIMIT.sql` adds a private PostgreSQL rate limiter. The API role can execute its function and has no direct access to its buckets. A function transaction enforces the existing rolling limits of eight attempts per normalized username and 40 per IP bucket in five minutes. Rejected attempts consume neither quota. Hosted auth fails closed if the function is unavailable.
- Live application of the rate-limit migration requires explicit approval and a fresh verified backup. `ALPHA1_SHARED_RATE_LIMIT_ROLLBACK.sql` revokes execution and schema access while preserving state. Pause hosted auth before rollback. The local development server can continue using its in-process limiter until migration.
- For Vercel, obtain the two restricted DSNs from the private local backend environment and copy them directly into the backend Production settings. Switch to Supavisor transaction mode on port 6543, remove the existing local `sslrootcert` parameter, and keep `sslmode=verify-full`. Generate a fresh session signing secret locally with `python3 -c "import secrets; print(secrets.token_urlsafe(48))"` and enter it directly in the dashboard. The backend includes only the public Supabase CA certificate. Set `ONELEDGER_SHARED_RATE_LIMIT=1` and expose Vercel system environment variables.
- After both projects deploy, verify auth in a signed-out browser, check proxy behavior and HTTP 429 responses, and confirm all four tiers and revision history before sharing the frontend production alias.

## Files and local development

- Backend routes and gates are in backend/app/main.py, session and entity checks in backend/app/security.py, employee workflows in backend/app/accounts.py, and reference queries in backend/app/accounting.py. HTTP and permission tests are under backend/tests/.
- Frontend pages are under frontend/app/(workspace)/. Navigation is in frontend/components/shell.tsx. The reference-data client and shared table are frontend/lib/accounting.ts and frontend/components/accounting-table.tsx.
- The application root is oneledger-1.0 3 within the opened workspace. This local copy had no Git metadata when inspected. Confirm the intended remote and working tree before any future Git operation.

From backend/, use the existing virtual environment or install backend/requirements.txt into a local virtual environment. Load the existing private backend/.env before starting FastAPI. Keep ONELEDGER_DATABASE_URL pointed at the restricted login and preserve ONELEDGER_SESSION_SECRET.

    set -a
    source .env
    set +a
    python -m uvicorn app.main:app --host 127.0.0.1 --port 8000
    python -B -m unittest discover -s tests

From frontend/, keep ONELEDGER_API_URL server-only in the local environment. Use npm ci if locked dependencies need installation.

    npm run dev
    npm run dev:https
    npm run lint
    npm run build -- --webpack

The normal local frontend uses port 3000. Use https://127.0.0.1:3443/login with the trusted local development certificate for Safari. The production build and TypeScript check passed before the database cutover. Chrome passed accounting and employee workflow checks with fixture identities and live reference reads. WebKit and Chrome passed secure-session checks over HTTPS. After cutover, all 19 backend tests passed, local FastAPI returned HTTP 200 on /health, and live read checks passed with the restricted database login. A fresh real-account browser smoke test after cutover remains useful before deployment.

## Roadmap

1. **Phase 1** — Core infrastructure and authentication
2. **Phase 2** — Employee management and entity permissions
3. **Phase 3** — Subsidiary Registry, Corporate Chart of Accounts and database security
4. **Phase 4** — Functional ERP mapping
5. **Phase 5** — Live Journal Entry Manager, Corporate Chart of Accounts management, Review Center and pre-posting intercompany approval
6. **Phase 6** — CSV importing and validation, unmapped account and import exception review
7. **Phase 7** — Live General Ledger
8. **Phase 8** — Trial Balance
9. **Phase 9** — Financial statements
10. **Phase 10** — Corporate consolidation, intercompany matching, discrepancy review and elimination approvals
11. **Phase 11** — Role-specific UI and performance improvements
12. **Phase 12** — Final testing and deployment

## Alpha 2 implementation increment 1

User authorization: publish alpha-2 and begin Phase 5; keep Alpha 1 production unchanged. New pure rules and 10 passing isolated tests cover monetary precision, line balancing, source mapping revision validation, entity/date/period checks, explicit intercompany counterparties, independent review, and stale approval rejection. No API integration, database-backed drafts, transactional posting, UI changes or COA mutations yet. Schema compatibility and hosted Alpha 1 acceptance remain outstanding. No database writes or deployment requested. Vercel Git deployment guards are included in both app roots for alpha-2 and alpha-2-*.

## Alpha 2 — database compatibility inspection (2026-12-07)

Supabase connection verified. Read-only inspection confirmed 51 registry rows, 44 corporate accounts, 176 approved mappings and 176 audit events, four legacy journal batches (two posted and two soft-deleted drafts), eight journal lines, ten journal audits, four posted transactions and four ledger links. No orphans in tested references; legacy source codes are null. Inspected ledger RLS and restricted runtime grants remain in place. See PHASE5_SCHEMA_COMPATIBILITY.md and PHASE5_SCHEMA_SNAPSHOT.json. No database writes, migrations, isolated restore or deployment performed. Vercel previously verified no alpha-2 deployments and both production projects still at 8d43a20. Next: scoped account catalog, additive draft/review design and isolated integration tests.

## Alpha 2 — scoped journal catalog increment

Implemented an authenticated read-only journal catalog in FastAPI and entity-specific account selection in the Next.js AG Grid worksheet. Uses existing reference grants: local employees see only approved active source codes for their assigned entities' registry tiers; HQ/admin see active corporate codes. Viewer editing is disabled; consolidated entity excluded. No database writes or new grants. Local drafts use a new per-user/entity/catalog namespace; existing Alpha 1 browser drafts are left untouched and not automatically imported. Posting remains disabled. Five isolated mocked-connection catalog tests passed, and four ASGI tests were added but not executed in this environment. Full frontend build and live role/browser checks are outstanding. No deployment authorized. Single-entity worksheet is a provisional Phase 5 design decision.

## Alpha 2 — persistent draft backend proposal

Implemented strict draft request models, feature-gated FastAPI read/save/discard routes, and proposed additive private draft metadata and audit migration using existing journal tables. Nine isolated input contract tests passed; ASGI and PostgreSQL integration tests are pending. No migration applied or deploy performed. Proposed policy: owner-only drafts within current entity scope, allow incomplete/unbalanced drafts, save exact decimal strings, optimistic revision, soft discard. Database capability is disabled by default. Frontend saved-draft integration and isolated migration rehearsal remain required.

Draft UI and allowlisted same-origin server proxy added to Alpha 2 source. Database-backed save remains disabled until migration approval and capability configuration. Local-only fallback retained; no actual persisted draft verification or full frontend build performed.

## Alpha 2 — Phase 5 source candidate

Review Center, independent intercompany submission/approval/rejection/reopen, transactional posting with audit/ledger links and retry recognition, linked reversal drafts, and administrator COA create/edit/deactivate are implemented as development source and proposed SQL. Eight new request-contract tests passed in isolation (Pydantic 2.13.5; exact file hashes verified). A text replacement defect in staged SQL was corrected before branch publication. PostgreSQL rehearsal harness was added but not run, full frontend build/ASGI/browser verification still pending. See PHASE5_CANDIDATE.md. Phase 5 is NOT acceptance-complete; no live migration/deployment, no feature flags enabled in production. Existing live reporting is not changed. Reversal is limited to new Phase 5 postings; classification and one-counterparty policy are provisional.

## Phase 5 provisional handoff / Phase 6 start

Phase 5 feature development provisionally closed; acceptance checklist remains entirely outstanding. No live migration or deployment approved. Phase 6 begins with offline CSV validation and ten passing isolated tests; original trans.csv unavailable, proposed canonical format requires confirmation. No upload UI, persistence, exception queue, duplicate enforcement or import posting yet. See PHASE5_ACCEPTANCE_CHECKLIST.md and PHASE6_PLAN.md. Preserve Alpha 1 production; do not enable import posting before Phase 5 sign-off.

## Phase 4 recheck / Phase 6 CSV Format v1 (2026-12-07)

Read-only Supabase recheck confirms 44 total and approved mappings per tier, 176 active destinations, 176 matching current revision audit events (destination and approver), zero missing audit events, 44 corporate accounts and 51 registry rows. Both Vercel production deployments READY at 8d43a20 on alpha-1. Phase 4 remains implementation/data-verified complete; one hosted permissions/history smoke check added to acceptance checklist. No production mutation performed. User confirmed there is no prescribed trans.csv format. OneLedger CSV Format v1 adopted, with blank and synthetic sample files in frontend/public/templates/. Existing offline validator supports the chosen headers; no new parser logic or integrated upload tested in this increment. Duplicate transaction enforcement and upload UI remain outstanding. See PHASE6_CSV_FORMAT.md.
