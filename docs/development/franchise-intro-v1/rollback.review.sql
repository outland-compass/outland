-- REVIEW ONLY. Restores exact audited production definition. Does not modify
-- quest releases or delete any metadata. Execute only as an approved migration.
create or replace function public.sideworld_player_release_get_v1(p_actor uuid,p_release_id uuid)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare r canon.quest_releases;
begin
  if p_actor is null or not player.can_use_release_v1(p_actor,p_release_id) then return null; end if;
  select * into r from canon.quest_releases where id=p_release_id;
  if not found then return null; end if;
  return jsonb_build_object('versionId',r.id,'questId',r.source_draft_id,
    'revision',r.source_revision,'visibility',r.visibility,
    'contentHash',r.engine_content_hash,'document',r.document);
end $$;
