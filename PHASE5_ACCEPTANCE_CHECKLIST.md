# Phase 5 acceptance — school demo

Status: provisionally closed for feature development, acceptance pending. Do not mark verified or apply a live migration. Phase 6 development may proceed independently. Preserve Alpha 1 production. Prioritize accounting correctness and access control, not multi-device, load, or commercial UI testing.

- [ ] Verify fresh isolated restore of existing data/schema/grants; run three Phase 5 migrations in order and compare legacy rows.
- [ ] Create, save incomplete draft, reopen, edit, reject stale revision, and discard with audit.
- [ ] Test subsidiary-only and corporate access, local versus corporate codes, viewer restrictions, administrator-only mutations.
- [ ] Post balanced journal; verify every ledger row, link, batch status and audit; reject unbalanced or invalid amounts.
- [ ] Verify locked-period and inactive-account rejection and remap invalidation.
- [ ] Concurrent duplicate post retry creates only one batch; force an audit insertion failure and verify all ledger writes roll back.
- [ ] Submit intercompany journal, prevent self-approval and unauthorized review; reject, reopen, resubmit, approve and post; invalidate stale approval.
- [ ] Create and post exact linked reversal; preserve original records; test intercompany reversal approval.
- [ ] Create, edit description and deactivate corporate account; verify audit and historical classification protection.
- [ ] Run restricted-grant checks and operational rollback; preserve records.
- [ ] Run full backend suite and frontend typecheck/build, then one authenticated desktop browser smoke test.
- [ ] Alpha 1 hosted Phase 4 smoke check: admin sees all four ERP tiers and approval history; subsidiary accountant/viewer cannot access mapping management. No live test mutation needed. Live read-only verification already confirmed 176 approved mappings, all active destinations, and 176 matching current audit events.
- [ ] Record actual results, fix failures, accept Phase 5. Separate approval required for production migration/deployment.

Use existing PHASE5_CANDIDATE.md and guarded backend/tests/test_phase5_rehearsal.py. The test harness itself is unexecuted; review it against the restore before using. No approval to provision paid resources. Track fixes in Phase 5 even while Phase 6 is underway.
