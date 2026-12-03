-- Read-only post-rehearsal / post-migration verification; no fixtures are written.
begin read only;
select has_function_privilege('service_role','public.sideworld_player_page_hero_v1(uuid,uuid,text,uuid)','EXECUTE') as service_allowed,
 not has_function_privilege('anon','public.sideworld_player_page_hero_v1(uuid,uuid,text,uuid)','EXECUTE') as anon_denied,
 not has_function_privilege('authenticated','public.sideworld_player_page_hero_v1(uuid,uuid,text,uuid)','EXECUTE') as authenticated_denied;
-- Verify one existing entitled non-admin private actor and exact registered hero.
-- Empty result means fixture unavailable, NOT a pass.
with eligible as (
 select r.id release_id,g.actor_id,s->>'id' screen_id,a.id asset_id
 from canon.quest_releases r join player.private_access g on g.release_id=r.id and g.revoked_at is null
 cross join lateral jsonb_path_query(r.document,'$.scenes[*].screens[*]') s
 join canon.quest_visual_assets a on a.id::text=s->'hero'->>'assetId' and a.draft_id=r.source_draft_id
 where r.visibility='private' and r.document->>'screenModelVersion'='1' and s->'hero'->>'mode'='asset'
 and a.approval_status='approved' and a.approved_at is not null and a.approved_by is not null
 and nullif(trim(a.rights_note),'') is not null
 and a.visual_role in ('scene_backdrop','sketchbook','atlas') and a.mime_type='image/webp'
 and a.width between 128 and 4096 and a.height between 128 and 4096
 and not exists(select 1 from shared.user_roles u where u.user_id=g.actor_id and u.role::text in ('OWNER','ADMIN'))
 order by r.id,s->>'id' limit 1
)
select public.sideworld_player_page_hero_v1(actor_id,release_id,screen_id,asset_id) is not null as exact_allowed,
 public.sideworld_player_page_hero_v1(null,release_id,screen_id,asset_id) is null as no_actor_denied,
 public.sideworld_player_page_hero_v1(actor_id,release_id,'not-a-canonical-screen',asset_id) is null as wrong_screen_denied,
 public.sideworld_player_page_hero_v1(actor_id,release_id,screen_id,null) is null as wrong_asset_denied
from eligible;
rollback;
