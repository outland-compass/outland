-- Staging only. One migration transaction, never a production migration.
do $check$
begin
 if not exists(select from supabase_migrations.schema_migrations where version='20261217143907'
   and name='olympus_private_registry_staging_v1')
   or (select count(*) from shared.user_roles where role='OWNER')<>1
   or (select count(*) from olympus.agents)<>35
   or exists(select from olympus.agents where state<>'not_activated')
   or exists(select from olympus.permissions)
 then raise exception 'unexpected staging target'; end if;
end $check$;
create role olympus_console_executor nologin noinherit;
grant olympus_console_executor to postgres;
create schema olympus_console;
revoke all on schema olympus_console from public,anon,authenticated,service_role;
create table olympus_console.founder (id uuid primary key);
insert into olympus_console.founder select user_id from shared.user_roles where role='OWNER';
alter table olympus_console.founder enable row level security;
create policy founder_gate on olympus_console.founder for select to olympus_console_executor using(true);
grant usage on schema olympus_console,olympus,public to olympus_console_executor;
grant select on olympus_console.founder to olympus_console_executor;
grant execute on function public.has_app_role(public.app_role[]) to olympus_console_executor;
grant select on olympus.teams,olympus.agents,olympus.versions to olympus_console_executor;
grant insert on olympus.agents,olympus.versions,olympus.events to olympus_console_executor;
grant update(revision,published,state,policy_epoch) on olympus.agents to olympus_console_executor;
grant select(agent),delete on olympus.permissions to olympus_console_executor;
grant usage on sequence olympus.events_seq_seq to olympus_console_executor;
grant execute on function olympus.edit(text,bigint,text,jsonb),olympus.create_draft(text,text,text,text,text,text),olympus.verify_tree() to olympus_console_executor;
create policy team_read on olympus.teams for select to olympus_console_executor using(true);
create policy roster_read on olympus.agents for select to olympus_console_executor using(true);
create policy roster_create on olympus.agents for insert to olympus_console_executor
 with check (approval='proposed' and state='not_activated' and not pilot);
create policy roster_edit on olympus.agents for update to olympus_console_executor
 using(state in ('not_activated','suspended')) with check(state in ('not_activated','suspended'));
create policy version_read on olympus.versions for select to olympus_console_executor using(true);
create policy append_version on olympus.versions for insert to olympus_console_executor with check(true);
create policy read_revoke on olympus.permissions for select to olympus_console_executor using(true);
create policy revoke_only on olympus.permissions for delete to olympus_console_executor using(true);
create policy append_audit on olympus.events for insert to olympus_console_executor with check(true);
-- PostgREST sets the verified JWT subject. Match the staging auth.uid() source
-- without requiring schema auth access for a new role. The live OWNER check
-- independently resolves auth.uid() inside the existing has_app_role function.
create function olympus_console.subject_id() returns uuid language sql stable security invoker
 set search_path='' as $$
 select coalesce(nullif(current_setting('request.jwt.claim.sub',true),''),
  nullif(current_setting('request.jwt.claims',true),'')::jsonb->>'sub')::uuid
$$;
revoke all on function olympus_console.subject_id() from public,anon,authenticated,service_role;
grant execute on function olympus_console.subject_id() to olympus_console_executor;
alter table olympus.events add column actor uuid;
create function olympus_console.attribute_event() returns trigger language plpgsql security invoker
 set search_path='' as $$
begin
 if current_user='olympus_console_executor' then
   new.actor:=olympus_console.subject_id();
   if new.actor is null then raise exception 'missing actor'; end if;
 end if;
 return new;
end $$;
revoke all on function olympus_console.attribute_event() from public,anon,authenticated,service_role;
create trigger console_audit before insert on olympus.events for each row execute function olympus_console.attribute_event();

create function olympus_console.dispatch(action text,input jsonb) returns jsonb language plpgsql security definer
 set search_path=pg_catalog,pg_temp as $$
declare result jsonb;
begin
 if olympus_console.subject_id() is null or not exists(select 1 from olympus_console.founder where id=olympus_console.subject_id())
    or public.has_app_role(array['OWNER']::public.app_role[]) is not true then
    raise exception 'owner required' using errcode='42501';
 end if;
 if action='roster' then
   select jsonb_build_object('teams',(select jsonb_agg(t order by display_name) from olympus.teams t),
      'agents',(select jsonb_agg(a order by name) from
       (select id,name,team,job,approval,state,revision,published,supervisor from olympus.agents) a)) into result;
 elsif action='history' and jsonb_typeof(input)='string' then
   select coalesce(jsonb_agg(jsonb_build_object('version',version,'profile',profile,'created_at',created_at)
     order by version desc),'[]'::jsonb) into result from olympus.versions where agent=input#>>'{}';
 elsif action='create' and jsonb_typeof(input)='object'
   and input-array['id','name','team','job','mandate','supervisor']='{}'::jsonb and octet_length(input::text)<8192 then
   -- Run the hierarchy check before returning to the unprivileged caller.
   set constraints olympus.acyclic immediate;
   result:=jsonb_build_object('revision',olympus.create_draft(input->>'id',input->>'name',input->>'team',
     input->>'job',input->>'mandate',nullif(input->>'supervisor','')));
 elsif action='edit' and jsonb_typeof(input)='object'
   and input-array['id','expected','operation','data']='{}'::jsonb
   and input->>'operation' in ('draft','publish','suspend') then
   result:=jsonb_build_object('revision',olympus.edit(input->>'id',(input->>'expected')::bigint,
       input->>'operation',input->'data'));
 else raise exception 'unsupported request' using errcode='22023'; end if;
 return result;
end $$;
revoke all on function olympus_console.dispatch(text,jsonb) from public,anon,authenticated,service_role;
grant create on schema olympus_console to olympus_console_executor;
alter function olympus_console.dispatch(text,jsonb) owner to olympus_console_executor;
revoke create on schema olympus_console from olympus_console_executor;
grant usage on schema olympus_console to authenticated;
grant execute on function olympus_console.dispatch(text,jsonb) to authenticated;
create function public.olympus_staging_console_v1(action text,input jsonb) returns jsonb
 language sql security invoker set search_path='' as $$
 select olympus_console.dispatch(action,input)
$$;
revoke all on function public.olympus_staging_console_v1(text,jsonb) from public,anon,authenticated,service_role;
grant execute on function public.olympus_staging_console_v1(text,jsonb) to authenticated;
revoke olympus_console_executor from postgres;
notify pgrst,'reload schema';
