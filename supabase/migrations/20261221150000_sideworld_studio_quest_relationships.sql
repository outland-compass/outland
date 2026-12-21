-- Read-only editorial edges. Do not expose descriptions, metadata or phase-bound arcs.
create function public.sideworld_studio_quest_relationships(p_franchise uuid)
returns jsonb language sql stable security definer set search_path = ''
as $$
 select coalesce(jsonb_agg(jsonb_build_object(
   'id', r.id, 'a', r.character_a_id, 'b', r.character_b_id, 'type', r.relationship_type
 ) order by r.id), '[]'::jsonb)
 from canon.character_relationships r
 join canon.franchises f on f.id=r.franchise_id and f.status='active'
 join universe.universes u on u.id=f.universe_id and u.status='active'
 join canon.characters a on a.id=r.character_a_id and a.franchise_id=f.id and a.canon_status='approved'
 join canon.characters b on b.id=r.character_b_id and b.franchise_id=f.id and b.canon_status='approved'
 where r.franchise_id=p_franchise and r.canon_status='approved'
   and r.valid_from_phase is null and r.valid_to_phase is null
$$;
revoke all on function public.sideworld_studio_quest_relationships(uuid) from public, anon, authenticated;
grant execute on function public.sideworld_studio_quest_relationships(uuid) to service_role;
-- Rollback after disabling the entity flag:
-- drop function public.sideworld_studio_quest_relationships(uuid);
