-- REVIEW ONLY: service-role RPCs for existing Studio admin workflow.
-- No data activation. Generate an actual migration and rehearse before deploying.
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
