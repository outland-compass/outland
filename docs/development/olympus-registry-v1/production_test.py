"""Generate a rollback-only test on disposable PostgreSQL 17."""
import hashlib
import json
import sys
import production_review as review

if sys.argv[1:] == ['--local-source']:
    source = sys.stdin.read()
elif len(sys.argv) == 1:
    agents = []
    evidence = {}
    teams = {f't{i}':f'T{i}' for i in range(8)}
    for i in range(35):
        key, team = f'test{i}', f't{i%8}'
        agents.append(dict(id=key, sector=team, name=key, role='test', mandate='fixture',
                           approval='approved' if i<26 else 'proposed', pilot_adapter=i<8,
                           runtime_status='not_activated', reports_to='darko'))
        if i<26:
            evidence[f'agents/{team}/{key}.md'] = "test ' ; --"
    data = json.dumps(dict(agents=agents, evidence=evidence, teams=teams)).encode()
    review.SOURCE = hashlib.sha256(data).hexdigest()
    source = f"select olympus.import_once('{review.SOURCE}',convert_from(decode('{data.hex()}','hex'),'UTF8')::jsonb);"
else:
    sys.exit('invalid test mode')

for bad in [source+';select 1;',source.replace(review.SOURCE,'0'*64),source.replace("decode('","decode('ff")]:
    try:
        review.ingest(bad)
    except ValueError:
        continue
    raise AssertionError('accepted altered source')

review.LEDGER = hashlib.md5(b'fixture',usedforsecurity=False).hexdigest()
print("""begin;
create role anon nologin;
create role authenticated nologin;
create role service_role nologin;
create schema supabase_migrations;
create table supabase_migrations.schema_migrations(version text,name text);
insert into supabase_migrations.schema_migrations values ('fixture','initial');""")
print(review.schema())
print(f"insert into supabase_migrations.schema_migrations values ('new','{review.NAME}');")
print(review.ingest(source))
print(review.ingest(source))

# Run the exact guards as nested blocks and require the expected failure.
def rejects(sql, reason):
    block = sql.split('$')[2].strip()
    assert block.startswith('begin') and block.endswith('end')
    print(f"""do $negative$
begin
 {block};
 raise exception 'unexpected acceptance';
exception when raise_exception then
 if sqlerrm <> '{reason}' then raise; end if;
end $negative$;""")


print("grant usage on schema olympus to anon;")
rejects(review.CHECK, 'unexpected registry privileges')
print("revoke usage on schema olympus from anon;")
print("insert into supabase_migrations.schema_migrations values ('unexpected','other');")
rejects(review.baseline(True), 'unexpected registry baseline')
print("rollback;")
