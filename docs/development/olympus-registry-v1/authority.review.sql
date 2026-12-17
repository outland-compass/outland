-- Disposable PostgreSQL cluster only. The service cannot list or modify any row.
begin;
create role olympus_policy_reader nologin noinherit nosuperuser nobypassrls;
create role olympus_decision_service nologin noinherit nosuperuser nobypassrls;
grant usage on schema olympus to olympus_policy_reader, olympus_decision_service;
grant select(id,approval,state,policy_epoch) on olympus.agents to olympus_policy_reader;
grant select(agent,client_hash,capability,franchise,draft,revision) on olympus.permissions to olympus_policy_reader;
create policy active_only on olympus.agents for select to olympus_policy_reader
 using (approval='approved' and state='active');
create policy current_bindings on olympus.permissions for select to olympus_policy_reader
 using (exists(select 1 from olympus.agents a where a.id=permissions.agent and a.policy_epoch=permissions.revision));
-- Bound function has a non-login owner with column grants and RLS. No public API.
grant create on schema olympus to olympus_policy_reader;
alter function olympus.decision(text,text,text,text,text) owner to olympus_policy_reader;
revoke create on schema olympus from olympus_policy_reader;
alter function olympus.decision(text,text,text,text,text) security definer;
alter function olympus.decision(text,text,text,text,text) set search_path = pg_catalog, olympus, pg_temp;
revoke all on function olympus.decision(text,text,text,text,text) from public;
grant execute on function olympus.decision(text,text,text,text,text) to olympus_decision_service;
commit;
