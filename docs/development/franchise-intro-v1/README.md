# Franchise introduction projection — review candidate

Related: #118, Player PR outland-compass/sideworld_app#340.

The existing production RPC is SECURITY DEFINER, with an empty search path and EXECUTE only for postgres and service_role. Keep these properties and the existing actor entitlement check. Use the existing canonical franchise metadata; no new table, grants, release revision, or engine hash. The SQL proposal intentionally lives outside the migration directory until Supabase CLI generation and staging validation are possible. It is not an applied migration.

Acceptance before activation:
1. Verify backup/restore readiness; staging connection currently returned a timeout.
2. Test authorized actor and unauthorized actor against identical release, two independent franchise scopes, no metadata, candidate metadata, wrong scope, invalid media values, and unchanged release document/hash. Existing Player parser fails closed for malformed/unapproved values.
3. Add guarded Studio franchise-level write/read support (exact owner/admin, universe and franchise scope, compare-and-swap on previous intro, explicit approval, preserve other metadata). No browser access to service-role RPC.
4. Confirm approved remote MP4 SHA-256 against original. Local ETag comparison was reported as matching but direct download from this environment failed.
5. Green coordinated PR CI, owner merge, green main CI, existing production deployment workflow; then scoped metadata activation and fresh authenticated Solo playthrough. No publication or multiplayer change.

Rollback: restore exact prior RPC definition using rollback candidate, or disable the optional metadata key with an approved CAS update. Never restore a full database solely to revert this feature. Full production backup readiness remains mandatory before migration.

## Production migration (generated)

`supabase/migrations/20261203132721_sideworld_franchise_intro_projection_v1.sql` is the CLI-generated form of the reviewed SQL. Production ledger version is assigned at apply time and the file is renamed afterwards if it differs (see #109).
