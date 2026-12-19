"""Offline review only. No driver, network, deployment or production credentials."""
from hashlib import sha256
from pathlib import Path
import re
import sys

LEDGER = '72e843cb5c7f2ed0c7f0715ad52f1b7a'
SOURCE = 'a7f9e2ccbb912fccbd2496b043baf7e46ba63eb5599a03b491a9bcea58fe07b0'
SCHEMA = '698c7929f42e79ee95763ca0ec12a34a55ea0aefe498dd126a9d0dc7c265cff1'
NAME = 'olympus_private_registry_v1'
ROOT = Path(__file__).resolve().parent


def baseline(importing):
    count = 1 if importing else 0
    return f"""set local lock_timeout = '3s';
set local statement_timeout = '30s';
set local search_path = pg_catalog;
do $guard$
begin
 if current_user <> 'postgres' or current_setting('server_version_num')::int / 10000 <> 17
 or (select count(*) from pg_roles where rolname in ('anon','authenticated','service_role')) <> 3
 or exists(select from pg_roles where rolname like 'olympus%')
 or (select count(*) from pg_namespace where nspname like 'olympus%') <> {count}
 or (select count(*) from supabase_migrations.schema_migrations where name='{NAME}') <> {count}
 or (select md5(string_agg(version,',' order by version)) from supabase_migrations.schema_migrations
     where name is distinct from '{NAME}') is distinct from '{LEDGER}'
 then raise exception 'unexpected registry baseline'; end if;
end $guard$;
"""


CHECK = """set local search_path = pg_catalog;
do $verify$
begin
 if (select count(*) from pg_tables where schemaname='olympus' and rowsecurity)<>8
 or exists(select from pg_tables where schemaname='olympus' and not rowsecurity)
 or exists(select from pg_policies where schemaname='olympus')
 or exists(select from pg_proc where pronamespace='olympus'::regnamespace and prosecdef)
 or exists(select from pg_roles r where rolname in ('anon','authenticated','service_role') and
   (has_schema_privilege(r.oid,'olympus','USAGE,CREATE')
    or exists(select from pg_class c where c.relnamespace='olympus'::regnamespace and c.relkind='r'
      and has_table_privilege(r.oid,c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER'))
    or exists(select from pg_proc p where p.pronamespace='olympus'::regnamespace
      and has_function_privilege(r.oid,p.oid,'EXECUTE'))))
 then raise exception 'unexpected registry privileges'; end if;
end $verify$;
"""


def schema():
    raw = (ROOT / 'forward.review.sql').read_bytes()
    if sha256(raw).hexdigest() != SCHEMA:
        raise ValueError('schema drift')
    body = raw.decode().split('begin;\n', 1)[1].removesuffix('commit;\n')
    return baseline(False) + body + """
revoke all on schema olympus from anon, authenticated, service_role;
revoke all on all tables in schema olympus from anon, authenticated, service_role;
revoke all on all sequences in schema olympus from anon, authenticated, service_role;
revoke all on all functions in schema olympus from anon, authenticated, service_role;
""" + CHECK


def ingest(stream):
    # Accept only the hex payload from the pinned offline exporter. Never run stdin.
    match = re.fullmatch(r"select olympus\.import_once\('([0-9a-f]{64})',convert_from\(decode\('([0-9a-f]+)','hex'\),'UTF8'\)::jsonb\);\n?", stream)
    if not match or match[1] != SOURCE or sha256(bytes.fromhex(match[2])).hexdigest() != SOURCE:
        raise ValueError('unrecognized source')
    return baseline(True) + CHECK + f"""
do $load$
declare
 raw bytea := decode('{match[2]}','hex');
 data jsonb := convert_from(raw,'UTF8')::jsonb;
 expected text := '{SOURCE}';
begin
 if encode(sha256(raw),'hex')<>expected then raise exception 'source mismatch'; end if;
 perform olympus.import_once(expected,data);
 if (select count(*) from olympus.imports)<>1
 or (select count(*) from olympus.teams)<>8
 or (select count(*) from olympus.versions)<>26
 or (select count(distinct agent) from olympus.events where action='import' and revision=1)<>35
 or (select count(*) from olympus.events)<>35
 or exists(select from olympus.versions where version<>1 or profile<>'{{}}'::jsonb)
 or exists(select from olympus.agents where revision<>1 or policy_epoch<>1)
 or exists(select from olympus.relationships) or exists(select from olympus.memories)
 or exists(select from jsonb_each_text(data->'teams') t left join olympus.teams u on u.id=t.key
           where u.display_name is distinct from t.value)
 or exists(select from jsonb_array_elements(data->'agents') x left join olympus.agents a on a.id=x->>'id'
           where (a.name,a.job,a.team,a.mandate,coalesce(a.supervisor,'darko'),a.approval,a.pilot,a.state,a.instructions,a.published) is distinct from
           (x->>'name',x->>'role',x->>'sector',x->>'mandate',x->>'reports_to',x->>'approval',(x->>'pilot_adapter')::boolean,x->>'runtime_status',data->'evidence'->>('agents/'||(x->>'sector')||'/'||(x->>'id')||'.md'),
            case when x->>'approval'='approved' then 1::bigint end))
 then raise exception 'registry parity mismatch'; end if;
 if olympus.import_once(expected,data)<>'unchanged' then raise exception 'non-idempotent'; end if;
end $load$;
""" + (ROOT / 'reconcile.review.sql').read_text() + """
set constraints all immediate;
"""


if __name__ == '__main__':
    if sys.argv[1:] == ['schema','huzcukdovavejejwohey']:
        sys.stdout.write(schema())
    elif sys.argv[1:] == ['import','huzcukdovavejejwohey']:
        sys.stdout.write('begin;\n' + ingest(sys.stdin.read()) + 'commit;\n')
    else:
        sys.exit('Expected reviewed operation and project reference')
