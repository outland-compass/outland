-- Latest approved start/restart; keep existing saved run for explicit Resume.
-- Reuse the approved catalog resolver and the existing actor authorization.
-- No table, policy, release, entitlement or run writes.
begin;
create function public.sideworld_player_latest_approved_release_v1(p_actor uuid,p_release_id uuid)
returns uuid
language sql stable security definer
set search_path = ''
as $function$
 select case
   -- Explicit QA/unlisted private links retain their existing exact-version semantics.
   when current_release.visibility='private_qa'
     or coalesce(d.catalog_metadata->>'visibility','')<>'private-preview'
   then current_release.id
   else (
     select approved.id from canon.quest_releases approved
     where approved.id=public.sideworld_catalog_resolve_v1(p_actor,d.catalog_metadata->>'slug')
       and approved.source_draft_id=d.id and approved.visibility='private'
       and approved.document->>'contractVersion'='1'
       and approved.document->>'screenModelVersion'='1'
   ) end
 from canon.quest_releases current_release
 join canon.quest_drafts d on d.id=current_release.source_draft_id
 where p_actor is not null
   and current_release.id=p_release_id
   and current_release.visibility in ('private','private_qa')
   and player.can_use_release_v1(p_actor,current_release.id)
$function$;
revoke all on function public.sideworld_player_latest_approved_release_v1(uuid,uuid) from public,anon,authenticated;
grant execute on function public.sideworld_player_latest_approved_release_v1(uuid,uuid) to service_role;
create or replace function public.sideworld_player_library_list_v1(p_actor uuid)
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
   select l.*,c.name city,f.name franchise,
          public.sideworld_player_latest_approved_release_v1(p_actor,l.version_id) latest_approved_id
   from latest l
   join canon.quest_drafts d on d.id=l.quest_id
   left join geo.cities c on c.id=d.city_id
   left join canon.franchises f on f.id=d.franchise_id
   order by (run_id is not null) desc,run_updated_at desc nulls last,updated_at desc,version_id
   limit 21
 )
 select coalesce(jsonb_agg(jsonb_build_object(
    'versionId',version_id,'runId',run_id,'accessMode',visibility,
    'city',city,'franchise',franchise,'latestApprovedVersionId',latest_approved_id)
    order by (run_id is not null) desc,run_updated_at desc nulls last,updated_at desc,version_id),'[]'::jsonb)
 from bounded;
$function$;

revoke all on function public.sideworld_player_library_list_v1(uuid) from public,anon,authenticated;
grant execute on function public.sideworld_player_library_list_v1(uuid) to service_role;
do $$
begin
 if has_function_privilege('anon','public.sideworld_player_latest_approved_release_v1(uuid,uuid)','execute')
 or has_function_privilege('authenticated','public.sideworld_player_latest_approved_release_v1(uuid,uuid)','execute')
 or not has_function_privilege('service_role','public.sideworld_player_latest_approved_release_v1(uuid,uuid)','execute')
 or has_function_privilege('anon','public.sideworld_player_library_list_v1(uuid)','execute')
 or has_function_privilege('authenticated','public.sideworld_player_library_list_v1(uuid)','execute') then
  raise exception 'Unsafe latest release grants';
 end if;
 if public.sideworld_player_latest_approved_release_v1(null,null) is not null
 or public.sideworld_player_library_list_v1(null)<>'[]'::jsonb then
  raise exception 'Null actor must not resolve a release';
 end if;
end $$;
commit;
