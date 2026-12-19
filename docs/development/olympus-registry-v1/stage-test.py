"""SQL preflight for a disposable PostgreSQL instance, never for a shared database."""
import hashlib
import subprocess
import sys
from pathlib import Path

program = str(Path(__file__).with_name('staging.py'))
bad = subprocess.run([sys.executable,program,'--target','unknown'],capture_output=True)
assert bad.returncode != 0 and not bad.stdout
sql = subprocess.check_output([sys.executable,program,'--target','clgpxvyflycudzhdzjlv'],text=True)
assert 'commit;' not in sql.lower()
print("""begin;
create role anon nologin;
create role authenticated nologin;
create role service_role nologin;
create schema supabase_migrations;
create table supabase_migrations.schema_migrations(version text);
insert into supabase_migrations.schema_migrations values('synthetic');""")
print(sql.replace('445b097b3d7b4d2ad0d78f30313a46c1',hashlib.md5(b'synthetic',usedforsecurity=False).hexdigest()))
print('rollback;')
