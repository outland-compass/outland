# Latest approved Player entry and private catalog continuity

Status: review-only SQL proposal; no production apply. Pair with Player PR #374.

- Discover retains its exact, entitlement-checked catalog resolver.
- My Adventures retains saved run identity and exposes a separate latest approved release ID.
- Fresh entry/restart resolve the catalog-approved release for the same quest; explicit Resume retains the saved run and progress. Private QA and unlisted private links retain exact-version semantics. A stale approval for a listed private preview must fail closed, not silently use an older version.
- The existing service-only owner/admin private editor RPC carries forward an existing valid catalog approval atomically ONLY when the same private release, public projection, cover and other public metadata remain unchanged. The existing release guard, content/hash compare-and-set, roles and grants remain active. Hidden, unapproved, invalid or public-facing changed listings are not automatically approved. Published release content remains immutable. Raw SQL writes are not this guarded authoring path.
- Preserve prior public review identity/time; increment generation when carrying forward the fingerprint. No new table, entitlement, public gameplay release, content or test-run mutation.

## Validation and delivery
The catalog and artwork prerequisites already exist in production but are currently review SQL rather than normal migration files in this repository. Run this proposal after both existing proposals in the disposable Database CI workflow, then run the rollback script before rolling back the dependencies. The isolated synthetic fixture models legacy coexistence of two canonical releases; temporarily disables only the release guard inside the rollback-only fixture to seed historical data, then restores it immediately. Never run fixtures against production. Existing staging lacks catalog/library/private editor prerequisites; do not install unrelated missing migrations just to bypass CI.

Before production: pass Database CI and paired Player CI, verify backup and rollback readiness, compare exact live definitions and grants, explicitly authorize SQL deployment, apply via tracked migration ledger, then deploy paired Player code using existing main CI + manual workflow. Verify actual catalog resolver and authenticated cold entry/restart/resume. Restore previous functions using rollback if necessary. No automatic changes to public copy or media approvals.
