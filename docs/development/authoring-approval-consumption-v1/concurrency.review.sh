#!/usr/bin/env bash
# Only run in GitHub Actions on the existing disposable Docker Supabase stack.
set -euo pipefail
test "${GITHUB_ACTIONS:-}" = true
db_container=$(docker ps --filter 'name=supabase_db_' --format '{{.ID}}' | head -n 1)
test -n "$db_container"
folder=docs/development/authoring-approval-consumption-v1
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
sql() {
  docker exec -i -e PGOPTIONS='-c statement_timeout=30000 -c lock_timeout=20000' "$db_container" psql -X -qAt -v ON_ERROR_STOP=1 -U postgres -d postgres "$@"
}
session() {
  local app=$1; shift
  docker exec -i -e PGAPPNAME="$app" -e PGOPTIONS='-c statement_timeout=30000 -c lock_timeout=20000' "$db_container" psql -X -qAt -v ON_ERROR_STOP=1 -U postgres -d postgres "$@"
}
eq() { if [[ "$1" != "$2" ]]; then printf 'Expected %s, got %s\n' "$2" "$1" >&2; exit 1; fi; }
await_state() {
  local app=$1 condition=$2
  for _ in {1..60}; do
    if [[ "$(sql -c "select count(*) from pg_stat_activity where application_name='$app' and ($condition)")" = 1 ]]; then return; fi
    sleep .1
  done
  echo "Session $app did not reach expected state" >&2; exit 1
}
# This explicitly installs review proposals on disposable CI, NOT migrations.
{ echo 'begin;'; cat docs/development/reviewed-private-fork-v1/forward.review.sql "$folder/forward.review.sql" "$folder/setup.review.sql"; echo 'commit;'; } | sql
sql < "$folder/fixture.review.sql"
eq "$(sql -c 'select count(*) from canon.authoring_approval_receipts')" 0
# Rehearse the actually deployed catalog-aware canonical save and projection.
# Install the already-reviewed catalog proposal only on disposable CI, then
# overlay the exact production function snapshots and exercise the new wrapper
# in a transaction that rolls back all fixture rows and snapshot definitions.
legacy_save_hash=$(sql -c "select md5(pg_get_functiondef('public.sideworld_private_release_editor_save_v1(uuid,uuid,text,jsonb,text)'::regprocedure))")
sql < docs/development/consumer_catalog_editorial_v1_PROPOSED.sql
{ echo 'begin;'; cat "$folder/production-functions.snapshot.review.sql" "$folder/production-catalog.fixture.review.sql"; echo 'rollback;'; } | sql
eq "$(sql -c 'select count(*) from canon.authoring_approval_receipts')" 0
eq "$(sql -c "select md5(pg_get_functiondef('public.sideworld_private_release_editor_save_v1(uuid,uuid,text,jsonb,text)'::regprocedure))")" "$legacy_save_hash"
eq "$(sql -c "select count(*) from canon.quest_drafts where id='ab600000-0000-4000-8000-000000000006'")" 0
sql < docs/development/consumer_catalog_editorial_v1_ROLLBACK.sql
eq "$(sql -c "select count(*) from information_schema.columns where table_schema='canon' and table_name='quest_drafts' and column_name='catalog_metadata'")" 0
echo 'PASS: production function compatibility fixture rolled back and original CI baseline restored'
# Freeze exact claims and candidates separately from worker sessions so each
# retries byte-equivalent JSONB even if wall-clock seconds change.
sql <<'SQL'
CREATE TABLE canon.approval_test_inputs(n integer PRIMARY KEY, claims jsonb, candidate jsonb);
INSERT INTO canon.approval_test_inputs VALUES
 (10,canon.approval_test_claims(10,3,'a','b'),canon.approval_test_document(3,'same nonce')),
 (20,canon.approval_test_claims(20,4,'a','b'),canon.approval_test_document(4,'first competing write')),
 (21,canon.approval_test_claims(21,4,'a','c'),canon.approval_test_document(4,'second competing write'));
SQL
apply() { printf "select public.sideworld_private_authoring_approved_save_v1(claims,candidate)->>'kind' from canon.approval_test_inputs where n=%s" "$1"; }
race() {
 local left=$1 right=$2 expected=$3
 # A has already saved but has not committed; B must wait on an actual lock.
 session sw_approval_a -c "begin; $(apply "$left"); select pg_sleep(8); commit;" >"$tmp/a" 2>&1 &
 local a=$!
 await_state sw_approval_a "wait_event='PgSleep'"
 session sw_approval_b -c "$(apply "$right")" >"$tmp/b" 2>&1 &
 local b=$!
 await_state sw_approval_b "wait_event_type='Lock'"
 wait "$a" || { cat "$tmp/a"; return 1; }
 wait "$b" || { cat "$tmp/b"; return 1; }
 grep -qx saved "$tmp/a" || { cat "$tmp/a"; return 1; }
 eq "$(cat "$tmp/b")" "$expected"
}
race 10 10 approval_consumed
race 20 21 conflict
eq "$(sql -c 'select count(*) from canon.authoring_approval_receipts')" 2
eq "$(sql -c "select count(*) from canon.authoring_approval_receipts where approval_id='ab900000-0000-4000-8000-000000000021'")" 0
eq "$(sql -c "select document->>'synopsis' from canon.quest_releases where source_draft_id='ab600000-0000-4000-8000-000000000003'")" 'same nonce'
eq "$(sql -c "select document->>'synopsis' from canon.quest_releases where source_draft_id='ab600000-0000-4000-8000-000000000004'")" 'first competing write'
# A permit may expire while waiting for the canonical release row.
session sw_approval_hold -c "begin; select id from canon.quest_releases where source_draft_id='ab600000-0000-4000-8000-000000000005' for update; select pg_sleep(8); commit;" >"$tmp/hold" 2>&1 &
hold=$!
await_state sw_approval_hold "wait_event='PgSleep'"
sql -c "insert into canon.approval_test_inputs select 30,canon.approval_test_claims(30,5,'a','b')||jsonb_build_object('expiresAt',floor(extract(epoch from clock_timestamp()))::bigint+3),canon.approval_test_document(5,'expired during wait')"
session sw_approval_expiring -c "$(apply 30)" >"$tmp/expiring" 2>&1 &
expiring=$!
await_state sw_approval_expiring "wait_event_type='Lock'"
wait "$hold"; wait "$expiring"
eq "$(cat "$tmp/expiring")" approval_expired
eq "$(sql -c 'select count(*) from canon.authoring_approval_receipts')" 2
# Disable without deleting the append-only replay history.
sql < "$folder/disable.review.sql"
eq "$(sql -c "select has_function_privilege('service_role','public.sideworld_private_authoring_approved_save_v1(jsonb,jsonb)','EXECUTE')")" f
eq "$(sql -c 'select count(*) from canon.authoring_approval_receipts')" 2
echo 'PASS: atomic approval save, replay/ABA, competing edits, expiry during lock, retained receipts'
# Next CI step must stop the disposable stack -- committed synthetic rows must never leave it.
