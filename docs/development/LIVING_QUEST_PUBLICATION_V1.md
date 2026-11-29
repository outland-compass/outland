# Living Quest V1 — founder approved 2026-11-29

**Status:** approved architecture; database foundation proposed in code; not applied or activated.
Publish does not freeze the quest identity. It freezes only a particular internal content snapshot.

## Authority and identity
- Reuse the existing canonical quest draft identity and `canon.quest_releases` immutable published snapshots; no duplicate quest/content registry.
- `canon.quest_publications` maps a single stable entry per draft to its current published release. The first published release ID remains the permanent entry ID (e.g. the existing R17 link if R17 is first published).
- `canon.quest_publication_events` is append-only through the guarded RPC. Generation compare-and-swap prevents concurrent updates and ABA races.
- Active public runs continue against their exact existing release ID, revision and engine content hash. New runs resolve the current published pointer. Do not resolve the pointer again on resume/actions/media. Old snapshots remain published/entitled for existing runs; do not retire them on pointer change.
- A rollback moves the pointer to a previously published, still eligible and revalidated snapshot. It does not overwrite history or mutate existing runs.
- A working candidate is private; use the existing Scene Screens release authority/fork contract, not the historical original draft. The next candidate is created automatically on first edit after publication; no manual revision management or media copying.
- Save changes and Publish Changes are distinct. Candidate edits invalidate approval attestations. Only real editorial, field and media approvals on that exact candidate may satisfy publication. No synthetic approvals, public access bypass, automatic AI publication or change to existing private R17.

## Verified production audit
Production currently has 21 private and 1 private QA release; no published release. Existing release guard forbids document/hash mutation of published releases. Run creation validates the exact source draft, revision and hash. Canonical release/draft/run tables are RLS enabled and directly inaccessible to anon/authenticated/service_role. Use service-only RPCs with server-side actor checks.
Studio contains a proposed but not deployed lifecycle authority/fork migration and UI. Reuse/reconcile it; don't create a competing fork mechanism.
Player's configured runtime rejects published access modes, its HTTP start accepts only private/QA, and private art routes are gated to private/QA. Public discovery is currently exact-ID environment configured. Therefore public publication must remain disabled until published run and earned-media access are implemented and verified for a non-admin authenticated player.
The applied migration ledger has entries not aligned with the repository's main migrations; reconcile before staging deployment. Staging project was reachable by metadata but its SQL query timed out. Backup/restore readiness not verified.

## Rollout
1. Review the proposed additive SQL; reconcile migration ledger and install in staging using the repository's migration convention. Run the disposable transaction-rollback SQL test. Check actual security grants and advisors. No production DDL yet.
2. Studio: reuse existing validated fork/authority and candidate editing; automate exact clone on first edit of published content; preserve source asset pins and hash validation; implement actual independent approvals, atomic Promote/Publish Changes and rollback UI with pointer generation and candidate hash.
3. Player: add stable entry lookup for new starts, bind actual resolved snapshot to run; maintain existing direct private links, auth, exact release pinning, and current-screen media gates. Ensure reload/resume always uses stored run's release, not the current pointer. Add public catalog using only approved published metadata. Do not expose full documents or answer keys.
4. Stage integrated tests with two quests, cross-draft denial, stale edits, missing/revoked approval, unchanged private R17, existing public run across promotion and rollback, all artwork/puzzles and unauthorized/future media requests. Verify non-admin flow and rollback.
5. Green PR CI across repositories, verified backup/restore, explicitly authorized production migration and activation; no automatic public R17 publication. Before activation, rollback the additive SQL only if both new tables are empty (drop the new trigger/functions/tables in dependency order). After activation, preserve history and disable entry resolver/UI via feature flag rather than deleting records. Operational content rollback uses the promote RPC with exact prior approved snapshot.

The proposed SQL is kept outside the auto-applied migrations directory until staging verification; the SQL regression test has not yet run. This is not a completed end-to-end release.
