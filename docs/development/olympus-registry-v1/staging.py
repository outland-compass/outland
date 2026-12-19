"""Build only the private schema for an authorized staging rehearsal. No network."""
import hashlib
from pathlib import Path
import sys

if sys.argv[1:] != ['--target','clgpxvyflycudzhdzjlv']:
    raise SystemExit('Only outland-staging is permitted')
source = Path(__file__).with_name('forward.review.sql').read_bytes()
if hashlib.sha256(source).hexdigest() != '698c7929f42e79ee95763ca0ec12a34a55ea0aefe498dd126a9d0dc7c265cff1':
    raise SystemExit('Schema changed. Review the new digest before use.')
# Supabase records the migration as one transaction. Do not embed transaction control.
sql = source.decode().split('begin;\n',1)[1].removesuffix('commit;\n')
print("""do $guard$
begin
 if (select md5(string_agg(version,',' order by version)) from supabase_migrations.schema_migrations)
     is distinct from '445b097b3d7b4d2ad0d78f30313a46c1'
    or to_regnamespace('olympus') is not null
    or exists(select 1 from pg_roles where rolname like 'olympus%') then
  raise exception 'unexpected staging baseline';
 end if;
end $guard$;""")
print(sql)
print("""revoke all on schema olympus from anon, authenticated, service_role;
revoke all on all tables in schema olympus from anon, authenticated, service_role;
revoke all on all sequences in schema olympus from anon, authenticated, service_role;
revoke all on all functions in schema olympus from anon, authenticated, service_role;
do $check$
begin
 if exists(select 1 from pg_roles where rolname in ('anon','authenticated','service_role')
    and has_schema_privilege(oid,'olympus','USAGE'))
 or exists(select 1 from pg_tables where schemaname='olympus' and not rowsecurity)
 or (select count(*) from pg_tables where schemaname='olympus') <> 8 then
   raise exception 'staging isolation check failed';
 end if;
end $check$;""")
