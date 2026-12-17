-- Disposable rehearsal. Intentionally outside supabase/migrations.
begin;
create schema olympus;
revoke all on schema olympus from public;
set local search_path = olympus, pg_catalog;
create table teams (
  id text primary key check (id ~ '^[a-z][a-z0-9-]{0,47}$'),
  display_name text not null check (btrim(display_name)<>'')
);
create table agents (
  id text primary key check (id ~ '^[a-z][a-z0-9-]{0,55}$' and id not in ('darko','founder-authoring') and id not like 'agent-%'),
  name text not null check (btrim(name)<>''),
  team text not null references teams,
  job text not null check (btrim(job)<>''),
  mandate text not null check (btrim(mandate)<>''),
  -- A null supervisor denotes the human founder, never an agent credential.
  instructions text,
  supervisor text references agents deferrable initially deferred,
  approval text not null default 'proposed' check (approval in ('approved','proposed')),
  state text not null default 'not_activated' check (state in ('not_activated','active','suspended','retired')),
  pilot boolean not null default false,
  revision bigint not null default 1 check (revision>0),
  policy_epoch bigint not null default 1,
  published bigint,
  check (state <> 'active' or (approval='approved' and published is not null))
);
create function verify_tree() returns trigger language plpgsql
set search_path = pg_catalog, olympus as $$
begin
 if exists (
   with recursive chain(id) as (
    select supervisor from agents where id=new.id
    union select a.supervisor from agents a join chain c on c.id=a.id
   ) select 1 from chain where id=new.id
 ) then raise exception 'reporting cycle'; end if;
 return null;
end $$;
create constraint trigger acyclic after insert or update of supervisor on agents
deferrable initially deferred for each row execute function verify_tree();

-- Only expression fields are authorable. Identity, relationships, memory and
-- effective authority are joined by ID, never accepted in a persona patch.
create table versions (
 agent text references agents, version bigint check (version>0),
 profile jsonb not null check (
   jsonb_typeof(profile)='object' and
   profile - array['personality','expertise','reasoning_style','communication','voice','appearance','animation','environment']::text[] = '{}'::jsonb
   and octet_length(profile::text)<=65536
 ),
 created_at timestamptz not null default clock_timestamp(),
 primary key (agent,version)
);
alter table agents add foreign key (id,published) references versions(agent,version);
create table imports (digest text primary key check (digest ~ '^[a-f0-9]{64}$'),
 snapshot jsonb not null, imported_at timestamptz default clock_timestamp());
create table events (seq bigint generated always as identity primary key,
 agent text not null references agents, action text not null, revision bigint not null,
 collaborator text not null default session_user, occurred_at timestamptz default clock_timestamp());
create table permissions (
 agent text references agents, client_hash text not null check (client_hash ~ '^[a-f0-9]{64}$'),
 capability text not null, franchise text not null, draft text not null,
 revision bigint not null, primary key(agent,client_hash,capability,franchise,draft)
);
create function create_draft(key text, label text, unit text, job_title text, brief text, parent_id text)
returns bigint language plpgsql set search_path = pg_catalog, olympus as $$
begin
 insert into agents(id,name,team,job,mandate,supervisor)
 values(key,label,unit,job_title,brief,parent_id);
 insert into versions(agent,version,profile) values(key,1,'{}');
 insert into events(agent,action,revision) values(key,'create',1);
 return 1;
end $$;
create table relationships (agent text references agents, peer text references agents,
 relation text, primary key(agent,peer,relation), check(agent<>peer));
create table memories (id bigint generated always as identity primary key,
 agent text not null references agents, scope text not null, source text not null,
 body text not null, expires_at timestamptz not null);

create function import_once(hash text, payload jsonb) returns text language plpgsql
set search_path = pg_catalog, olympus as $$
begin
 lock table agents in exclusive mode;
 if exists(select 1 from imports where digest=hash and snapshot=payload) then return 'unchanged'; end if;
 if exists(select 1 from imports) or exists(select 1 from agents) or exists(select 1 from teams) then
   raise exception 'target occupied or snapshot changed';
 end if;
 if jsonb_typeof(payload->'agents') is distinct from 'array' or jsonb_array_length(payload->'agents')=0 then
   raise exception 'empty import';
 end if;
 insert into imports values(hash,payload,clock_timestamp());
 insert into teams select key,value from jsonb_each_text(payload->'teams');
 insert into agents(id,name,team,job,mandate,supervisor,approval,pilot,instructions)
 select x->>'id',x->>'name',x->>'sector',x->>'role',x->>'mandate',
 nullif(x->>'reports_to','darko'),x->>'approval',(x->>'pilot_adapter')::boolean,
 payload->'evidence'->('agents/'||(x->>'sector')||'/'||(x->>'id')||'.md') #>> '{}'
 from jsonb_array_elements(payload->'agents') x;
 insert into versions(agent,version,profile)
 select id,1,'{}' from agents where approval='approved';
 update agents set published=1 where approval='approved';
 insert into events(agent,action,revision) select id,'import',revision from agents;
 return 'imported';
end $$;

create function edit(target text, expected bigint, operation text, data jsonb)
returns bigint language plpgsql set search_path = pg_catalog, olympus as $$
declare a agents; next_rev bigint;
begin
 select * into strict a from agents where id=target for update;
 if expected is distinct from a.revision or a.state='retired' then raise exception 'conflict'; end if;
 next_rev := a.revision+1;
 if operation='draft' then
  insert into versions(agent,version,profile) values(target,next_rev,data);
 elsif operation='publish' then
  if a.approval<>'approved' then raise exception 'approval required'; end if;
  -- Restore an older presentation by publishing a fresh immutable copy.
  insert into versions(agent,version,profile)
    select target,next_rev,profile from versions where agent=target and version=(data->>'version')::bigint;
  if not found then raise exception 'unknown version'; end if;
  update agents set published=next_rev where id=target;
 elsif operation='suspend' then
  update agents set state='suspended', policy_epoch=policy_epoch+1 where id=target;
  delete from permissions where agent=target;
 else raise exception 'unsupported operation';
 end if;
 update agents set revision=next_rev where id=target;
 insert into events(agent,action,revision) values(target,operation,next_rev);
 return next_rev;
end $$;

-- This capability check is read-only. No founder mutation or activation API.
-- Publishing expression changes must not modify access. Use a separate epoch.

create function decision(who text, credential_hash text, tool text, scope_key text, draft_key text)
returns bigint language sql stable security invoker set search_path = pg_catalog, olympus as $$
 select a.policy_epoch from agents a join permissions p on p.agent=a.id
 where a.id=who and a.approval='approved' and a.state='active'
 and p.client_hash=credential_hash and p.capability=tool and p.franchise=scope_key
 and p.draft=draft_key and p.revision=a.policy_epoch
$$;
do $$ declare t text; begin
 for t in select tablename from pg_tables where schemaname='olympus' loop
  execute format('alter table olympus.%I enable row level security',t);
 end loop;
end $$;
revoke all on all functions in schema olympus from public;
revoke all on all tables in schema olympus from public;
revoke all on all sequences in schema olympus from public;
commit;
