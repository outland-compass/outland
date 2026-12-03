# Consumer Catalog editorial V1 — proposal

Related outland-compass/sideworld_ops#15 and Living Quest #111. **Not deployed, not approved for production DDL.** This is the smallest database-backed editorial listing contract; no additional quest identity, release pointer, auth or media registry.

## Scope
- One optional record per existing canonical draft identity. Title and teaser are independently reviewed public copy, not extracted automatically from private documents. City/franchise/series names are joined from existing canonical tables. The slug is stable and unique; generation CAS prevents stale edits.
- Explicit save hidden / approve and list coming soon / approve and list private preview / hide. The existing trusted Studio server independently authenticates actor; only existing OWNER/ADMIN roles can commit. Publishing this copy is never publishing a gameplay snapshot, granting access, modifying a quest or creating a revision.
- Local unsaved form edits do not change a public listing. Commit is explicit; no separate editorial draft workflow or duplicated registry. Approval is the operator's explicit commit of exact public copy. Do not imply independent release QA signoff.
- Preview visibility requires compatible existing private/private QA release, but is NOT an access decision. No private release ID returned by public projection. Keep private playback and access checks unchanged. Public commercial play will use the approved Living Quest stable entry pointer; not implemented here.
- Media paths deliberately excluded until approved public media contract is audited: never copy private art/Storage paths into a catalog. This first slice is text-only. Existing approved public artwork/trailers remain supported by current consumer clients. Add public media references only after verifying rights and explicit publication. 
- Public projection uses bounded stable slug cursor (100 per call); the current HTTP V1 API consumer cap is transitional. Do not silently truncate a larger live catalog; pagination end-to-end must be reviewed before exceeding existing client limits.
- Existing ENV catalog remains temporary until explicit cutover; never automatically merge hidden or unpublished entries from fallback after cutover. Existing private featured release shortcut is separate from public listing. Proposed Studio/Player integrations are NOT included in this SQL PR.

## Acceptance and rollout
1. Review #111 and this additive proposal together, confirm naming and no overlap. Reconcile applied migration ledger. Verify latest Supabase change guidance, backup/restore readiness and staging connectivity.
2. Apply reviewed SQL only to authorized staging; run rollback-only fixture tests (requires two unrelated canonical drafts, compatible preview, admin and clean catalog), security advisors, negative privilege tests. No production writes. Tests supplied, not executed in this PR.
3. Studio: reuse existing authenticated request/RPC path, explicit confirm for public copy, input bounds and stale generation handling. Player: server-only RPC read plus existing private entitlement handling; keep HTTP public allowlist and test two clients; fail closed if canonical source unavailable, never resurrect hidden listing via ENV fallback. Website continues same HTTP endpoint.
4. Green CI across repos, integrated staging test, backup and explicit production approval. No #111 activation or public play as part of editorial listing rollout.
5. Before activation, rollback only if table empty: drop three new functions by exact signatures, then drop new table without CASCADE. After activation, disable catalog integration, preserve records, hide entries explicitly as needed; never drop live data.

No existing release, approval timestamp, run, media binding, geography, role, or schema changed by authoring this proposal. Production audit confirmed 21 private/1 private QA/0 published releases and existing role checks; no catalog table detected. Supabase changelog markdown could not be fetched in this session; current API security documentation reviewed. No SQL execution or staging verification performed.
