-- Additive service-only read projection for Consumer App V2.
-- The Player authenticates the actor before invoking this RPC. Never grant it
-- to anon/authenticated: a service caller supplies the verified actor UUID.
-- No table, policy, content, entitlement or progress mutation.
begin;
create function public.sideworld_player_library_list_v1(p_actor uuid)
returns jsonb
language sql stable security definer
set search_path = ''
as $function$
 with eligible as (
   select r.id version_id,r.source_draft_id quest_id,r.source_revision,
          r.visibility,r.updated_at,r.engine_content_hash
   from canon.quest_releases r
   where p_actor is not null
     and r.visibility in ('private','private_qa')
     and r.document->>'contractVersion'='1'
     and r.document->>'screenModelVersion'='1'
     and player.can_use_release_v1(p_actor,r.id)
 ), candidates as (
   select e.*,q.id run_id,q.updated_at run_updated_at
   from eligible e
   left join lateral (
     select q.id,q.updated_at from player.quest_runs q
     where q.actor_id=p_actor and q.release_id=e.version_id
       and q.engine_content_hash=e.engine_content_hash
       and q.status in ('in_progress','completed')
     order by q.updated_at desc,q.id desc limit 1
   ) q on true
 ), latest as (
   -- One journey per canonical draft; prefer the actor's latest compatible
   -- saved run, not the latest release. Never transfer progress across revisions.
   select distinct on (quest_id) * from candidates
   order by quest_id,(run_id is not null) desc,run_updated_at desc nulls last,
            source_revision desc,version_id
 ), bounded as (
   select l.*,c.name city,f.name franchise
   from latest l
   join canon.quest_drafts d on d.id=l.quest_id
   left join geo.cities c on c.id=d.city_id
   left join canon.franchises f on f.id=d.franchise_id
   order by (run_id is not null) desc,run_updated_at desc nulls last,updated_at desc,version_id
   limit 21
 )
 select coalesce(jsonb_agg(jsonb_build_object(
    'versionId',version_id,'runId',run_id,'accessMode',visibility,
    'city',city,'franchise',franchise)
    order by (run_id is not null) desc,run_updated_at desc nulls last,updated_at desc,version_id),'[]'::jsonb)
 from bounded;
$function$;
revoke all on function public.sideworld_player_library_list_v1(uuid) from public, anon, authenticated;
grant execute on function public.sideworld_player_library_list_v1(uuid) to service_role;
-- Assert the security boundary before the transaction commits.
do $$
begin
 if has_function_privilege('anon','public.sideworld_player_library_list_v1(uuid)','execute')
 or has_function_privilege('authenticated','public.sideworld_player_library_list_v1(uuid)','execute')
 or not has_function_privilege('service_role','public.sideworld_player_library_list_v1(uuid)','execute') then
  raise exception 'Unsafe consumer library RPC grants';
 end if;
 if public.sideworld_player_library_list_v1(null) <> '[]'::jsonb then
  raise exception 'Null actor must return an empty library';
 end if;
end $$;
commit;
