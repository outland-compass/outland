#!/usr/bin/env bash
# Run ONLY on the disposable CI Supabase stack, not a linked/production database.
set -euo pipefail
db_container=$(docker ps --filter 'name=supabase_db_' --format '{{.ID}}' | head -n 1)
test -n "$db_container"
folder=docs/development/quest-authority-v1
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
sql() { docker exec -i "$db_container" psql -X -qAt -v ON_ERROR_STOP=1 -U postgres -d postgres "$@"; }
actor="'da100000-0000-4000-8000-000000000001'::uuid"
draft() { printf "'da600000-0000-4000-8000-%012d'::uuid" "$1"; }
document() { printf "(select document from canon.quest_draft_revisions where draft_id=%s and revision=%s)" "$(draft "$1")" "$2"; }
save() { printf "public.sideworld_quest_draft_save(%s,%s,%s,%s || '{\"draftEdit\":true}'::jsonb,'[]'::jsonb,null,'{}'::jsonb)" "$(draft "$1")" "$actor" "$2" "$(document "$1" "$2")"; }
create_release() { printf "public.%s(%s,%s,%s,repeat('a',64))" "$1" "$actor" "$(draft "$2")" "$3"; }
private_create() { create_release sideworld_player_private_release_create_v1 "$@"; }
qa_create() { create_release sideworld_player_qa_release_create_v1 "$@"; }
release_id() { sql -c "select id from canon.quest_releases where source_draft_id=$(draft "$1") and source_revision=$2"; }
edit() { printf "public.sideworld_private_release_editor_save_v1(%s,'%s'::uuid,repeat('%s',64),%s,repeat('%s',64))->>'kind'" "$actor" "$1" "$2" "$3" "$4"; }
eq() { local actual="$1" expected="$2"; if [[ "$actual" != "$expected" ]]; then printf 'expected %s, got %s\n' "$expected" "$actual" >&2; exit 1; fi; }
denied() {
  local query="$1" message="$2"
  if sql -c "$query" >"$tmp/denied" 2>&1; then echo "Expected write denial" >&2; exit 1; fi
  grep -F "$message" "$tmp/denied" >/dev/null || { cat "$tmp/denied" >&2; exit 1; }
}
# Check exact function definitions and privileges before and after rollback.
fingerprint() {
 sql -c "select oid::regprocedure::text||':'||md5(pg_get_functiondef(oid))||':'||coalesce(proacl::text,'') from pg_proc where oid in ('public.sideworld_quest_draft_save(uuid,uuid,integer,jsonb,jsonb,text,jsonb)'::regprocedure,'canon.sideworld_guard_release_v1()'::regprocedure) order by oid::regprocedure::text"
}
# Full migration replay already installed the approved guard. Preserve and
# verify that exact state; seed historical fixtures with the old definitions.
installed=$(fingerprint)
sql < "$folder/rollback.review.sql"
before=$(fingerprint)
# Seed two canonical releases using the old baseline, as already exists in production.
sql < "$folder/fixture.review.sql"
eq "$(sql -c "select $(private_create 5 1)->>'kind'")" created
eq "$(sql -c "select $(save 5 1)")" 2
eq "$(sql -c "select $(private_create 5 2)->>'kind'")" created
old=$(release_id 5 1)
latest=$(release_id 5 2)
sql < "$folder/forward.review.sql"
denied "select $(edit "$old" a "$(document 5 1) || '{\"historicalEdit\":true}'::jsonb" b)" "Historical release is read-only"
eq "$(sql -c "select $(edit "$latest" a "$(document 5 2) || '{\"currentEdit\":true}'::jsonb" b)")" saved
eq "$(sql -c "select engine_content_hash from canon.quest_releases where id='$old'")" "$(printf 'a%.0s' {1..64})"
denied "select $(save 5 2)" "historical draft is read-only"

# Ordinary legacy draft/release paths remain supported; stale legacy conversion is denied.
eq "$(sql -c "select $(private_create 1 1)->>'kind'")" created
eq "$(sql -c "select $(save 1 1)")" 2
legacy=$(release_id 1 1)
denied "select $(edit "$legacy" a "$(document 1 1) || '{\"screenModelVersion\":1}'::jsonb" b)" "Canonical release must use the current draft revision"
eq "$(sql -c "select $(private_create 1 2)->>'kind'")" created
converted=$(release_id 1 2)
eq "$(sql -c "select $(edit "$converted" a "$(document 1 2) || '{\"screenModelVersion\":1}'::jsonb" b)")" saved
denied "select $(save 1 2)" "historical draft is read-only"
denied "select $(edit "$converted" b "$(document 1 2)" c)" "Canonical release authority cannot be removed"

# Two independent sessions: wait for A to hold its transaction open, then
# assert B actually waits on a lock. No retries or false sequential passes.
race() {
 local first="$1" second="$2" outcome="$3" message="$4"
 docker exec -e PGAPPNAME=authority-race-a "$db_container" psql -X -qAt -v ON_ERROR_STOP=1 -U postgres -d postgres -c "begin; $first; select pg_sleep(8); commit;" >"$tmp/a" 2>&1 &
 local a=$! b i ready=0 blocked=0 rc=0
 for i in $(seq 1 60); do
   if [[ "$(sql -c "select count(*) from pg_stat_activity where application_name='authority-race-a' and wait_event='PgSleep'")" == 1 ]]; then ready=1; break; fi
   sleep 0.1
 done
 [[ "$ready" == 1 ]] || { cat "$tmp/a" >&2; return 1; }
 docker exec -e PGAPPNAME=authority-race-b "$db_container" psql -X -qAt -v ON_ERROR_STOP=1 -U postgres -d postgres -c "$second" >"$tmp/b" 2>&1 &
 b=$!
 for i in $(seq 1 40); do
   if [[ "$(sql -c "select count(*) from pg_stat_activity where application_name='authority-race-b' and wait_event_type='Lock'")" == 1 ]]; then blocked=1; break; fi
   sleep 0.1
 done
 wait "$a" || { cat "$tmp/a" >&2; return 1; }
 wait "$b" || rc=$?
 [[ "$blocked" == 1 ]] || { echo "Expected a genuine concurrent lock wait" >&2; cat "$tmp/b" >&2; return 1; }
 if [[ "$outcome" == denied ]]; then
   [[ "$rc" != 0 ]] && grep -F "$message" "$tmp/b" >/dev/null || { cat "$tmp/b" >&2; return 1; }
 else
   [[ "$rc" == 0 ]] && grep -Fx "$message" "$tmp/b" >/dev/null || { cat "$tmp/b" >&2; return 1; }
 fi
}

# Release wins -> stale draft save rejected (normal private creator).
race "select $(private_create 2 1)->>'kind'" "select $(save 2 1)" denied "historical draft is read-only"
grep -Fx created "$tmp/a"
eq "$(sql -c "select revision from canon.quest_drafts where id=$(draft 2)")" 1
eq "$(sql -c "select $(private_create 2 1)->>'kind'")" existing
# Draft wins -> old revision cannot become canonical (QA creator).
race "select $(save 3 1)" "select $(qa_create 3 1)->>'kind'" denied "Canonical release must use the current draft revision"
grep -Fx 2 "$tmp/a"
eq "$(sql -c "select count(*) from canon.quest_releases where source_draft_id=$(draft 3)")" 0
eq "$(sql -c "select $(qa_create 3 2)->>'kind'")" created
eq "$(sql -c "select $(qa_create 3 2)->>'kind'")" existing
denied "select $(save 3 2)" "historical draft is read-only"

# Studio and AI save against same release hash: exactly one winner, then
# re-read/reapply the non-overlapping second edit, preserving both.
eq "$(sql -c "select $(private_create 4 1)->>'kind'")" created
r=$(release_id 4 1)
doc="$(document 4 1)"
race "select $(edit "$r" a "$doc || '{\"studioEdit\":true}'::jsonb" b)" "select $(edit "$r" a "$doc || '{\"aiEdit\":true}'::jsonb" c)" result conflict
grep -Fx saved "$tmp/a"
current="(select document from canon.quest_releases where id='$r')"
eq "$(sql -c "select $(edit "$r" b "$current || '{\"aiEdit\":true}'::jsonb" c)")" saved
eq "$(sql -c "select (document->>'studioEdit'='true' and document->>'aiEdit'='true' and engine_content_hash=repeat('c',64))::text from canon.quest_releases where id='$r'")" true
eq "$(sql -c "select count(*) from canon.quest_releases where source_draft_id=$(draft 4)")" 1
eq "$(sql -c "select (not has_function_privilege('anon','public.sideworld_quest_draft_save(uuid,uuid,integer,jsonb,jsonb,text,jsonb)','EXECUTE') and not has_function_privilege('authenticated','public.sideworld_quest_draft_save(uuid,uuid,integer,jsonb,jsonb,text,jsonb)','EXECUTE') and has_function_privilege('service_role','public.sideworld_quest_draft_save(uuid,uuid,integer,jsonb,jsonb,text,jsonb)','EXECUTE'))::text")" true
sql < "$folder/rollback.review.sql"
eq "$(fingerprint)" "$before"
sql < "$folder/forward.review.sql"
eq "$(fingerprint)" "$installed"
echo 'PASS: legacy compatibility, canonical transition, historical release lockdown, both release races, release CAS/retry, ACL and exact rollback'
