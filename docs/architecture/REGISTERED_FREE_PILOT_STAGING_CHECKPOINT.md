# Registered free pilot — staging authorization checkpoint
Date: 2026-12-10 (Europe/Belgrade).
Scope: review-only transaction on existing isolated staging, using synthetic auth users and synthetic releases. No production changes, no permanent staging data.
 
## Evidence
- Existing staging authorization predicate matched the live production predicate before testing. Staging is not current with production migration history and initially had no quest releases/drafts.
- Ran the exact review SQL from this PR inside an explicit transaction, followed by fixture inserts and fail-fast SQL assertions.
- Confirmed registered verified ordinary actor allowed only when exact private release hash was enabled.
- Denied before enabling; denied unconfirmed, anonymous, banned, null, nonexistent actor, unrelated private release and private QA release; denied hash mismatch, disabled and expired entries.
- Confirmed no authenticated/anon SELECT on allowlist, no authenticated EXECUTE on internal predicate, no roles assigned to fixture users.
- Transaction rolled back. Separate query verified no pilot table, one original auth user, zero releases and zero drafts. No persistent fixture rows.
- This was authorization policy verification only, not real Auth email flow, not an actual gameplay E2E, not complete media/RPC regression and not migration/backup readiness.

## Dubai release gate
Production unique constraint sw_release_source_unique covers (source_draft_id, source_revision). Current normal private release create RPC uses that key and rejects existing rows whose visibility is private_qa. Dubai R6 is private_qa. Do not attempt to insert another R6 release or create a revision merely to bypass this boundary. Inspect existing Studio transition workflow; if no supported promotion, design controlled in-place promotion preserving document, hash, existing QA run access and receipt semantics, or use a properly reviewed next revision only with approval and verified media continuity. No release mutation in this PR.

## Remaining before activation
Complete full Player CI, verify staging email signup/recovery settings and SMTP, protected preview wired to staging only, current migrations and representative gameplay fixture E2E, release approval including media/field checks, backup/restore and explicit production migration authorization. Keep payment out of scope.
