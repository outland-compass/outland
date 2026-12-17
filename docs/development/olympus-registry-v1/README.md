# OLYMPUS private database contract

Review bundle only. Do not apply to production. From this directory on a disposable, empty PostgreSQL 17 database, run
`psql -X -v ON_ERROR_STOP=1 -f forward.review.sql -f acceptance.review.sql`.
The test creates 500 synthetic records and rolls them back. Run the reviewed OLYMPUS converter offline, pipe the generated SQL into the same disposable database twice, then run reconcile.review.sql. Require imported, unchanged, zero differences and no grants. Destroy the disposable instance after testing. Do not print the data SQL in CI.

The schema is private with RLS, invoker functions, no client policies and no application grants. The fixture runner owns it. No production role, Supabase API exposure, activation or issuer integration is included. Review a least-privilege deployment role separately before any hosted use. The decision function returns the current policy epoch only for an exact credential digest, ID, capability, franchise and draft binding. Empty draft denotes a franchise-only request, never a wildcard. It never authorizes a founder action.

The bootstrap snapshot is immutable import evidence, not a runtime fallback. Preserve all restrictions in instructions. The initial expression settings are empty. Do not infer or auto-grant privileges from prose. Before promotion verify the canonical migration ledger, environment drift, recovery exercise, audited role separation, server authentication, negative tests, and explicit founder authorization. Do not place this review bundle in the active migration path.

## Restricted channel and restore rehearsal
After the empty-installation acceptance suite, apply authority.review.sql in a disposable PostgreSQL cluster only. The policy reader owns a private, fixed-search-path function. It is not a login, has no BYPASSRLS and may select only required columns. The separate decision role may invoke that one function. No login credentials or memberships are created. Do not grant the reader role to a service account.

Database CI tests a synthetic grant, revocation and published version using recovery-fixture.review.sql and isolation.review.sql. It dumps olympus and restores into a fresh database in the same isolated cluster, then reruns isolation checks. Cluster roles already exist in this exercise. This is not proof of recovery from a production backup or a full cluster loss.
