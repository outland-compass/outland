# Creator pilot · disabled by default

This migration is for review only. Owner approval, verified backup/restore, grants review and an isolated rehearsal against the current schema are required before production. No roles or program data are seeded.

Use an empty, disposable PostgreSQL database. Run fixture.sql, the 20261227141000 migration, check.sql and the rollback file in that order with stop-on-error and PL/pgSQL assertions enabled. The fixture stands in for existing auth, catalog fingerprint, run and access dependencies. Never install the fixture on Supabase. Repeat with the real catalog functions on a disposable restore before release.

## Enrollment

The singleton program row controls enrollment until ends_at (exclusive). Individual extensions survive enrollment closure. Disabling the row immediately removes pilot-derived access and administration. Creator selection pins each reviewed slug to its currently approved private release. Prepare the row disabled, populate creator_selection only from explicitly approved slugs resolved with player.creator_catalog_release_v1, compare the selected IDs to editorial approval and enable only after a separate decision. A later catalog rotation fails closed until the selection is reviewed again. No fallback to latest draft, no private_access writes. Progress stays pinned and requires a current right.

The Player server calls public.sideworld_creator_v1 after verification. Only confirmed accounts can apply. The trusted actor is independent of request JSON. Only OWNER/ADMIN can review other people or issue invitations. Tickets are single-use bearer invitations with a digest at rest. Do not log request bodies, QR content or profile fields. The review list is for a small pilot. Decide retention and removal procedures before accepting personal information.

## Rollback

Disable entry points and the program, then use supabase/rollback/creator_pilot.sql only after checking the two shared functions against the baseline. It restores the prior access and resolver definitions, retaining isolated records for review. Reconcile later migrations first. Verify pre-existing access and QA windows. A future reactivation requires reapplying the reviewed function definitions.
