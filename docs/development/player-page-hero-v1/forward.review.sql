-- REVIEW ONLY. Apply through the approved canonical migration workflow.
-- Additive service-role-only lookup, no table, data or RLS changes.
-- Caller is the existing Player server, AFTER authenticated run ownership,
-- exact earned sequence and engine projection have been verified.
begin;
create function public.sideworld_player_page_hero_v1(
 p_actor uuid,p_release uuid,p_screen text,p_asset uuid
) returns jsonb
language sql stable security definer set search_path='' as $$
 select jsonb_build_object(
   'id',a.id,'releaseId',r.id,'releaseRevision',r.source_revision,
   'visibility',r.visibility,'screenId',p_screen,
   'draftId',a.draft_id,'revision',a.revision,'storagePath',a.storage_path,
   'sha256',a.source_sha256,'mimeType',a.mime_type,'approval',a.approval_status,
   'role',a.visual_role,'width',a.width,'height',a.height,'rightsCleared',true
 )
 from canon.quest_releases r
 join canon.quest_visual_assets a on a.id=p_asset and a.draft_id=r.source_draft_id
 where r.id=p_release
   and p_actor is not null and p_screen is not null and length(p_screen) between 1 and 128
   and r.visibility in ('private','private_qa')
   and r.document->>'screenModelVersion'='1'
   and player.can_use_release_v1(p_actor,r.id)
   -- Exactly one canonical page with this ID; never use legacy media pins as
   -- a grant to an unrelated hero. The browser cannot supply any of these selectors.
   and 1=(select count(*) from jsonb_path_query(r.document,'$.scenes[*].screens[*]') s
          where s->>'id'=p_screen)
   and exists(select 1 from jsonb_path_query(r.document,'$.scenes[*].screens[*]') s
          where s->>'id'=p_screen and s->'hero'->>'mode'='asset'
            and s->'hero'->>'assetId'=a.id::text)
   and a.revision between 1 and r.source_revision
   and a.approval_status='approved' and a.approved_by is not null and a.approved_at is not null
   and nullif(trim(a.rights_note),'') is not null
   and a.visual_role in ('scene_backdrop','sketchbook','atlas')
   and a.mime_type='image/webp' and a.width between 128 and 4096 and a.height between 128 and 4096
   and a.source_sha256 ~ '^[a-f0-9]{64}$'
   and a.storage_path=a.draft_id::text||'/r'||a.revision::text||'/'||a.source_sha256||'.webp'
$$;
revoke all on function public.sideworld_player_page_hero_v1(uuid,uuid,text,uuid) from public,anon,authenticated;
grant execute on function public.sideworld_player_page_hero_v1(uuid,uuid,text,uuid) to service_role;
commit;
