-- Private decision path for the isolated staging preview. No login or data grants to API clients.
do $$
begin
 if not exists(select from supabase_migrations.schema_migrations
   where version='20261217143907' and name='olympus_private_registry_staging_v1')
   or exists(select from olympus.agents where state<>'not_activated')
   or exists(select from olympus.permissions)
   or not exists(select from olympus.agents) then raise exception 'unexpected baseline'; end if;
end $$;
create role olympus_gateway_reader nologin noinherit;
grant olympus_gateway_reader to postgres;
create schema olympus_gateway;
revoke all on schema olympus_gateway from public,anon,authenticated,service_role;
create table olympus_gateway.channel (
 singleton boolean primary key default true check(singleton),
 fingerprint bytea not null check(octet_length(fingerprint)=32),
 expires_at timestamptz not null
);
alter table olympus_gateway.channel enable row level security;
revoke all on olympus_gateway.channel from public,anon,authenticated,service_role;
grant usage on schema olympus,olympus_gateway to olympus_gateway_reader;
grant select on olympus_gateway.channel to olympus_gateway_reader;
grant select(id,state,approval,policy_epoch) on olympus.agents to olympus_gateway_reader;
grant select(agent,client_hash,capability,franchise,draft,revision) on olympus.permissions to olympus_gateway_reader;
grant execute on function olympus.decision(text,text,text,text,text) to olympus_gateway_reader;
create policy channel_check on olympus_gateway.channel for select to olympus_gateway_reader using(expires_at>statement_timestamp());
create policy decision_status on olympus.agents for select to olympus_gateway_reader using(true);
create policy decision_binding on olympus.permissions for select to olympus_gateway_reader using(true);

create function olympus_gateway.resolve(payload jsonb) returns jsonb
language plpgsql stable security definer set search_path=pg_catalog,pg_temp as $$
declare
 proof text := nullif(current_setting('request.headers',true),'')::jsonb->>'x-olympus-channel';
 nonce text := payload->>'nonce';
 who text := payload->>'agent';
 epoch bigint;
begin
 if proof is null or length(proof)<>64 or not exists(
     select 1 from olympus_gateway.channel where fingerprint=sha256(convert_to(proof,'UTF8'))
       and expires_at>statement_timestamp()) then
   raise exception 'channel denied' using errcode='42501';
 end if;
 if nonce is null or nonce!~'^[0-9a-f-]{36}$' or octet_length(payload::text)>2048 then
   raise exception 'invalid request' using errcode='22023';
 end if;
 if payload = jsonb_build_object('nonce',nonce,'mode','rehearsal') then
  -- No identities or permissions in the response. The digest below is intentionally unbound.
  return (select jsonb_build_object('nonce',nonce,'agents',count(distinct a.id),
    'checked',count(*),'enabled',count(distinct a.id) filter(where a.state='active'),
    'grants',(select count(agent) from olympus.permissions),
    'allowed',count(olympus.decision(a.id,repeat('0',64),t.name,'staging/probe','')))
    from olympus.agents a cross join (values('get_franchise_context'),('preview_quest_copy'),('execute')) t(name));
 end if;
 if jsonb_typeof(payload)<>'object' or not (payload ?& array['nonce','agent','credentialHash','capability','franchise','draft'])
   or payload-array['nonce','agent','credentialHash','capability','franchise','draft']<>'{}'::jsonb
   or exists(select from jsonb_each(payload) where jsonb_typeof(value)<>'string')
   or who!~'^[a-z][a-z0-9-]{0,55}$' or payload->>'credentialHash'!~'^[a-f0-9]{64}$'
   then raise exception 'invalid request' using errcode='22023'; end if;
 if payload->>'capability' in ('get_franchise_context','get_character_context','get_character_reference_images',
   'get_quest_context','search_media_assets','get_media_asset','preview_quest_copy','preview_quest_structure','validate_quest_media') then
  epoch:=olympus.decision(who,payload->>'credentialHash',payload->>'capability',payload->>'franchise',payload->>'draft');
 end if;
 return jsonb_build_object('nonce',nonce,'agent',who,'allow',epoch is not null,'epoch',epoch);
end $$;
revoke all on function olympus_gateway.resolve(jsonb) from public,anon,authenticated,service_role;
grant create on schema olympus_gateway to olympus_gateway_reader;
alter function olympus_gateway.resolve(jsonb) owner to olympus_gateway_reader;
revoke create on schema olympus_gateway from olympus_gateway_reader;
create function public.olympus_gateway_staging_v1(payload jsonb) returns jsonb
language sql stable security invoker set search_path='' as $$
 select olympus_gateway.resolve(payload)
$$;
revoke all on function public.olympus_gateway_staging_v1(jsonb) from public,anon,authenticated,service_role;
grant usage on schema olympus_gateway to anon;
grant execute on function olympus_gateway.resolve(jsonb),public.olympus_gateway_staging_v1(jsonb) to anon;
revoke olympus_gateway_reader from postgres;
notify pgrst,'reload schema';
