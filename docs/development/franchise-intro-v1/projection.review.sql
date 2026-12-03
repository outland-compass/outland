-- REVIEW ONLY. Convert to a normal migration with Supabase CLI after staging,
-- backup/restore and CI verification. No metadata activation in this script.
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
