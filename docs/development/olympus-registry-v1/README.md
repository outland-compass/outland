# OLYMPUS private database contract

Review bundle only. Do not apply to production. From this directory on a disposable, empty PostgreSQL 17 database, run
`psql -X -v ON_ERROR_STOP=1 -f forward.review.sql -f acceptance.review.sql`.
The test creates 500 synthetic records and rolls them back. Run the reviewed OLYMPUS converter offline, pipe the generated SQL into the same disposable database twice, then run reconcile.review.sql. Require imported, unchanged, zero differences and no grants. Destroy the disposable instance after testing. Do not print the data SQL in CI.

The schema is private with RLS, invoker functions, no client policies and no application grants. The fixture runner owns it. No production role, Supabase API exposure, activation or issuer integration is included. Review a least-privilege deployment role separately before any hosted use. The decision function returns the current policy epoch only for an exact credential digest, ID, capability, franchise and draft binding. Empty draft denotes a franchise-only request, never a wildcard. It never authorizes a founder action.

The bootstrap snapshot is immutable import evidence, not a runtime fallback. Preserve all restrictions in instructions. The initial expression settings are empty. Do not infer or auto-grant privileges from prose. Before promotion verify the canonical migration ledger, environment drift, recovery exercise, audited role separation, server authentication, negative tests, and explicit founder authorization. Do not place this review bundle in the active migration path.

## Restricted channel and restore rehearsal
After the empty-installation acceptance suite, apply authority.review.sql in a disposable PostgreSQL cluster only. The policy reader owns a private, fixed-search-path function. It is not a login, has no BYPASSRLS and may select only required columns. The separate decision role may invoke that one function. No login credentials or memberships are created. Do not grant the reader role to a service account.

Database CI uses two network-isolated PostgreSQL 17 containers with independent data volumes. The source holds two synthetic identities, one suspended and one with a read grant. The recovery server starts with no OLYMPUS roles. CI recreates the two restricted NOLOGIN roles explicitly, restores the schema archive in one transaction and runs isolation.review.sql to verify the original access decisions and published profile.

The source also suspends the remaining identity after the dump. Before any client could connect, replay.review.sql applies that suspension to the recovered copy, rejects stale replay and verifies that the former read grant is denied. CI compares identity state, revisions, policy epochs, publication pointers and ordered audit actions on both servers.

This is a synthetic registry exercise. Production recovery still requires an independently verified backup, role inventory, a trusted record of changes after the backup and a separate isolated restore. Keep clients disconnected until all revocations are reconciled. If the event history is incomplete, keep execution disabled.

## Shared staging (separate from disposable role tests)
Only staging.py may package the reviewed schema for the named shared staging project. Match the project reference and name independently before sending any SQL. The ledger guard is an additional drift check. Use the migration API in one transaction. Keep the role and synthetic fixture scripts out of this deployment. Record the returned migration version and applied SQL checksum. Do not use a blanket migration push, or copy the staging ledger guard to production.

Import through a separately guarded transaction using the approved offline digest. Require empty initial grants and inactive states. Verify exact fields and all documents before committing. If verification fails, roll back the import. Leave an empty private schema for investigation. After a successful import, keep reads isolated and disable execution. Never erase an occupied registry as a rollback shortcut.

### Staging owner console
Only console.staging.sql targets the shared staging registry. The fixture and verification scripts require a separate disposable database. No new login or service key is provisioned. The invoker RPC delegates to a private function owned by a NOLOGIN role without bypass privileges. The pinned founder UUID and current OWNER role must both match. Each edit is attributed to auth.uid(). Generic ADMIN status is insufficient. Do not expose olympus or olympus_console via PostgREST. The founder may directly call the guarded RPC with an authenticated token. The preview UI is not an authorization boundary.

Emergency disable on staging: revoke execute on both the public invoker and private dispatch functions from authenticated in one transaction. Preserve versions, events and account mappings. No activation or authority issuance endpoint exists.

### Staging Gateway
gateway.staging.sql adds a private NOLOGIN reader, a narrow invoker RPC and an initially empty channel table. PostgREST uses the publishable role with a separate server-only channel proof checked in the private function. The publishable key alone cannot obtain decisions. Only the digest of the random credential is stored. Provision outside Git, with expiration. The public caller has no direct access to the registry or channel table. Revoke immediately by expiring the singleton channel. Never include the proof in a URL, client bundle or log.

The rehearsal action returns aggregate counts with an intentionally unbound digest and no identities. Exact per-call decisions use the current capability, scope, agent binding, revision, approval and activation. No mutations or founder actions are supported. gateway.verify.sql is exclusively for disposable fixtures. It must never be run on shared staging or production.
