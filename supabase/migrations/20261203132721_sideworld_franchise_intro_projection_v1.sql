-- SIDEWORLD Franchise Intro V2 (canonical projection + guarded Studio RPCs).
-- Generated with `supabase migration new`; SQL is the reviewed content of
-- docs/development/franchise-intro-v1/{projection,studio-guard}.review.sql.
-- No new table, no data write, no quest release/document/engine-hash change.
-- Rollback: docs/development/franchise-intro-v1/rollback.review.sql (+ drop of the two Studio RPCs).

-- Existing service-only RPC; unchanged signature, access predicate and document.
create or replace function public.sideworld_player_release_get_v1(p_actor uuid,p_release_id uuid)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare r canon.quest_releases; intro jsonb; result jsonb;
begin
  if p_actor is null or not player.can_use_release_v1(p_actor,p_release_id) then return null; end if;
  select * into r from canon.quest_releases where id=p_release_id;
  if not found then return null; end if;
  result := jsonb_build_object('versionId',r.id,'questId',r.source_draft_id,
    'revision',r.source_revision,'visibility',r.visibility,
    'contentHash',r.engine_content_hash,'document',r.document);
  -- Match both canonical draft identity and immutable release scope. Never
  -- expose arbitrary franchise metadata or trust a browser-supplied franchise.
  select jsonb_build_object('status',m->'status','title',m->'title',
    'version',m->'version','videoUrl',m->'videoUrl','sha256',m->'sha256')
    into intro
    from canon.quest_drafts d join canon.franchises f on f.id=d.franchise_id
    cross join lateral (select f.metadata->'franchiseIntro' as m) x
    where d.id=r.source_draft_id
      and f.universe_id=d.universe_id
      and f.id::text=r.document#>>'{scope,franchiseId}'
      and f.universe_id::text=r.document#>>'{scope,universeId}'
      and jsonb_typeof(m)='object'
      and m->>'status'='approved';
  if intro is not null then result:=result||jsonb_build_object('franchiseIntro',intro); end if;
  return result;
end $$;

-- Original ACL observed: postgres and service_role only. Preserve and assert.
do $$
begin
  if has_function_privilege('anon','public.sideworld_player_release_get_v1(uuid,uuid)','EXECUTE')
    or has_function_privilege('authenticated','public.sideworld_player_release_get_v1(uuid,uuid)','EXECUTE')
    or not has_function_privilege('service_role','public.sideworld_player_release_get_v1(uuid,uuid)','EXECUTE')
  then raise exception 'Unexpected release RPC privileges'; end if;
end $$;

create or replace function public.sideworld_studio_franchise_intro_get_v1(
  p_actor uuid,p_universe uuid,p_franchise uuid
) returns jsonb language plpgsql stable security definer set search_path='' as $$
declare v jsonb;
begin
  if p_actor is null or not exists(select 1 from shared.user_roles
    where user_id=p_actor and role::text in ('OWNER','ADMIN')) then
    return jsonb_build_object('kind','forbidden');
  end if;
  select metadata->'franchiseIntro' into v from canon.franchises
   where id=p_franchise and universe_id=p_universe;
  if not found then return jsonb_build_object('kind','unavailable'); end if;
  if v is null then return jsonb_build_object('kind','ready','intro',null); end if;
  -- Existing unexpected metadata must not be silently replaced or exposed.
  if jsonb_typeof(v) is distinct from 'object' or
    (v - array['status','title','version','videoUrl','sha256']) <> '{}'::jsonb
  then return jsonb_build_object('kind','malformed'); end if;
  return jsonb_build_object('kind','ready','intro',v);
end $$;
revoke all on function public.sideworld_studio_franchise_intro_get_v1(uuid,uuid,uuid)
 from public,anon,authenticated,service_role;
grant execute on function public.sideworld_studio_franchise_intro_get_v1(uuid,uuid,uuid) to service_role;

create or replace function public.sideworld_studio_franchise_intro_save_v1(
  p_actor uuid,p_universe uuid,p_franchise uuid,p_expected jsonb,p_intro jsonb
) returns jsonb language plpgsql security definer set search_path='' as $$
declare m jsonb; old_intro jsonb;
begin
  if p_actor is null or not exists(select 1 from shared.user_roles
    where user_id=p_actor and role::text in ('OWNER','ADMIN')) then
    return jsonb_build_object('kind','forbidden');
  end if;
  select metadata into m from canon.franchises
    where id=p_franchise and universe_id=p_universe for update;
  if not found then return jsonb_build_object('kind','unavailable'); end if;
  if jsonb_typeof(coalesce(m,'{}'::jsonb)) is distinct from 'object'
    then return jsonb_build_object('kind','invalid'); end if;
  old_intro:=m->'franchiseIntro';
  if coalesce(old_intro,'null'::jsonb) is distinct from coalesce(p_expected,'null'::jsonb)
    then return jsonb_build_object('kind','conflict'); end if;
  -- Null disables the optional intro. Otherwise require exact public-media
  -- fields; actual remote byte verification belongs to the trusted Studio server.
  if p_intro is not null and p_intro <> 'null'::jsonb then
    if jsonb_typeof(p_intro) is distinct from 'object' then return jsonb_build_object('kind','invalid'); end if;
    if not (p_intro ?& array['status','title','version','videoUrl','sha256'])
      or (p_intro - array['status','title','version','videoUrl','sha256']) <> '{}'::jsonb
      or p_intro->>'status' is distinct from 'approved'
      or jsonb_typeof(p_intro->'title') is distinct from 'string'
      or length(trim(p_intro->>'title')) not between 1 and 120
      or jsonb_typeof(p_intro->'version') is distinct from 'number'
      or coalesce(p_intro->>'version','') !~ '^[1-9][0-9]{0,8}$'
      or jsonb_typeof(p_intro->'sha256') is distinct from 'string'
      or coalesce(p_intro->>'sha256','') !~ '^[a-f0-9]{64}$'
      or jsonb_typeof(p_intro->'videoUrl') is distinct from 'string'
      or length(p_intro->>'videoUrl') > 2048
      or coalesce(p_intro->>'videoUrl','') !~ '^https://[a-z0-9]+[.]public[.]blob[.]vercel-storage[.]com/[A-Za-z0-9_./%~-]+[.](mp4|webm)$'
    then return jsonb_build_object('kind','invalid'); end if;
  end if;
  update canon.franchises set metadata=case when p_intro is null or p_intro='null'::jsonb
    then coalesce(m,'{}'::jsonb)-'franchiseIntro'
    else jsonb_set(coalesce(m,'{}'::jsonb),'{franchiseIntro}',p_intro,true) end
    where id=p_franchise and universe_id=p_universe;
  return jsonb_build_object('kind','saved','intro',coalesce(p_intro,'null'::jsonb));
end $$;
revoke all on function public.sideworld_studio_franchise_intro_save_v1(uuid,uuid,uuid,jsonb,jsonb)
 from public,anon,authenticated,service_role;
grant execute on function public.sideworld_studio_franchise_intro_save_v1(uuid,uuid,uuid,jsonb,jsonb) to service_role;

do $$
declare fn text;
begin
  foreach fn in array array[
    'public.sideworld_studio_franchise_intro_get_v1(uuid,uuid,uuid)',
    'public.sideworld_studio_franchise_intro_save_v1(uuid,uuid,uuid,jsonb,jsonb)'] loop
    if has_function_privilege('anon',fn,'EXECUTE') or has_function_privilege('authenticated',fn,'EXECUTE')
      or not has_function_privilege('service_role',fn,'EXECUTE') then
      raise exception 'Unexpected privileges: %',fn;
    end if;
  end loop;
end $$;
