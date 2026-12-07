# NS-06 release approval invalidation (review only)

Tracks #123, related #69 and Ops #15. Production baseline audited on 2026-12-07: trigger body MD5 4a7b614e3d474eef166f5351ecd33bb6; 24 existing releases, no editorial, field or media clearance timestamps. Existing authority and private CAS editor preserved. No content, flags, tables, grants, or production migration.

Proposed behavior: valid private document/hash change clears all three existing approval timestamps in the same guarded row update. Identical-content metadata changes do not clear them. Existing published/retired protection, exact-copy creation, latest authority checks, and publication constraint are unchanged.

This is only the invalidation layer. A future authorized approval/publication command must independently check exact current content hash under row lock, approved/entitled source, media evidence and field QA. Audit legacy out-of-document visual bindings and any future external media projection before using the publication gate. Do not treat this patch as permission to publish.

Existing disposable database CI runs forward.review.sql and fixture.review.sql in one rollback-only transaction after the authority concurrency fixture, then confirms original guard body fingerprint. rollback.review.sql records the inspected prior definition; do not blindly restore after concurrent schema changes. No live data writes. Before production: exact-head CI, hosted staging rehearsal, verified backup/restore readiness, live definition/ACL and R18 audit, explicit founder authorization. Only after approved deployment record actual applied migration in the migration ledger/repository.
