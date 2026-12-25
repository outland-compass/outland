# SIDEWORLD agent rules

**SIDEWORLD delivery rule (20 December 2026).** Use hosted staging only when a specific material risk cannot be tested safely with local tests, CI, a disposable restore or an isolated preview. A high-risk category alone does not require staging. Before making it a dependency, record the unresolved risk, why those checks fall short, the smallest isolated test and its pass condition in the issue or PR. Continue unrelated work. If the risk remains unresolved, hold only the affected action.

Verify the actual database target before testing. A preview connected to production counts as production. Keep existing isolation, security review, PR and passing CI requirements, backup and restore checks, rollback plans and explicit production approvals. This rule grants no deployment or write permission.

## Database design and reuse

Inspect the live schema read-only, migration history, grants, policies and application callers before proposing DDL. Reuse existing schemas and tables where their semantics and access rules match. Give each responsibility one authoritative implementation. Keep Olympus data in `olympus` and reference canonical SIDEWORLD records by ID. Keep one logical model across environments. Version migrations and API contracts, never schemas. A new schema requires a documented reason and Darko’s explicit architectural approval.

Preserve least privilege, RLS, existing data and OUTLAND compatibility. Prove isolation and rollback locally. Require PR checks before merge and separate explicit approval before a production change. Verify backup and restore readiness before production database migrations.

## SIDEWORLD CI cost policy · shared guidance

Before the first push, check for an open branch or PR covering the same work.
Coordinate ownership across sessions. Batch related edits locally, keep unrelated
or high-risk changes separate, and publish one reviewed head when ready.
Do not push unchanged content simply to get another run. Investigate failures
locally before retrying. Keep independent PR and exact main validation, deployment
authorization, required checks, isolation, backups and failure evidence intact.
Never mix receipts from different attempts or use local success as a skip signal.
Use the repository's existing local checks in a clean isolated checkout before
publishing. Compare rounded job minutes by runner including retries and cancelled
work, separately from elapsed time. Use regular deliveries for ongoing sampling.
Keep existing repository-specific approval and security requirements.
