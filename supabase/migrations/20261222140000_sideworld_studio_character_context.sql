-- Read only the requested approved cast. Studio determines the authorized franchise.
-- Exclude raw profiles, private notes, voice records, assets, AI rules and metadata.
create function public.sideworld_studio_character_context(p_franchise uuid, p_characters uuid[])
returns jsonb language sql stable security definer set search_path = ''
as $$
 select coalesce(jsonb_agg(
   jsonb_strip_nulls(jsonb_build_object('id', c.id, 'age', c.age))
   || coalesce((
     select jsonb_object_agg(k, v)
     from (values
       ('identity', c.identity_profile->'source_role'),
       ('personality', c.personality_profile->'source_description'),
       ('capabilities', c.knowledge_profile->'source_capabilities'),
       ('gameplay', c.knowledge_profile->'gameplay_function'),
       ('visual', c.visual_profile->'source_description')
     ) as fields(k, v)
     where jsonb_typeof(v)='string'
       and length(v #>> '{}') <= 400 and (v #>> '{}') ~ '[^[:space:]]'
   ), '{}'::jsonb)
   order by c.id
 ), '[]'::jsonb)
 from canon.characters c
 join canon.franchises f on f.id=c.franchise_id and f.status='active'
 join universe.universes u on u.id=f.universe_id and u.status='active'
 where c.franchise_id=p_franchise and c.canon_status='approved'
   and cardinality(p_characters) between 1 and 64 and array_ndims(p_characters)=1
   and c.id=any(p_characters)
$$;
revoke all on function public.sideworld_studio_character_context(uuid,uuid[]) from public, anon, authenticated;
grant execute on function public.sideworld_studio_character_context(uuid,uuid[]) to service_role;
-- Rollback after disabling the Studio reader:
-- drop function public.sideworld_studio_character_context(uuid,uuid[]);
