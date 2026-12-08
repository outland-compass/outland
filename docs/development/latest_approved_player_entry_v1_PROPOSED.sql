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
CREATE OR REPLACE FUNCTION public.sideworld_private_release_editor_save_v1(
  p_actor uuid, p_release uuid, p_expected_hash text,
  p_document jsonb, p_new_hash text
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $fn$
DECLARE r canon.quest_releases; meta jsonb; before_preview jsonb; after_preview jsonb; gen bigint;
BEGIN
  IF p_actor IS NULL OR p_release IS NULL OR NOT EXISTS(
    SELECT 1 FROM shared.user_roles u WHERE u.user_id=p_actor
      AND u.role::text IN ('OWNER','ADMIN')
  ) THEN RETURN jsonb_build_object('kind','unavailable'); END IF;
  IF p_expected_hash IS NULL OR p_expected_hash !~ '^[0-9a-f]{64}
     OR p_new_hash IS NULL OR p_new_hash !~ '^[0-9a-f]{64}
     OR p_document IS NULL OR jsonb_typeof(p_document)<>'object'
     OR pg_column_size(p_document)>250000 OR p_document->>'contractVersion'<>'1'
  THEN RETURN jsonb_build_object('kind','invalid'); END IF;
  SELECT * INTO r FROM canon.quest_releases WHERE id=p_release FOR UPDATE;
  IF NOT FOUND OR r.visibility NOT IN ('private','private_qa') THEN
    RETURN jsonb_build_object('kind','unavailable');
  END IF;
  IF r.engine_content_hash<>p_expected_hash THEN
    RETURN jsonb_build_object('kind','conflict');
  END IF;
  IF r.document=p_document AND r.engine_content_hash=p_new_hash THEN
    RETURN jsonb_build_object('kind','unchanged','contentHash',r.engine_content_hash);
  END IF;
  -- A changed document and changed hash are required together by the
  -- canonical release guard; never weaken that guard here.
  IF r.document=p_document OR r.engine_content_hash=p_new_hash THEN
    RETURN jsonb_build_object('kind','invalid');
  END IF;
  -- A private content save may carry forward ONLY an already-valid catalog
  -- approval of this exact release, with its public projection unchanged.
  IF r.visibility='private' AND r.document->>'screenModelVersion'='1'
    AND p_document->>'screenModelVersion'='1' THEN
    SELECT d.catalog_metadata INTO meta FROM canon.quest_drafts d
      WHERE d.id=r.source_draft_id FOR UPDATE;
    IF meta->>'visibility'='private-preview'
      AND meta->>'previewReleaseId'=r.id::text
      AND meta->>'sourceRevision'=r.source_revision::text
      AND meta->>'approvedBy' IS NOT NULL AND meta->>'approvedAt' IS NOT NULL
      AND meta->>'generation' ~ '^[0-9]{1,18}
  RETURN jsonb_build_object('kind','saved','releaseId',r.id,
     'revision',r.source_revision,'contentHash',p_new_hash);
END
$fn$; THEN
      gen:=(meta->>'generation')::bigint;
      -- Serialize against concurrent cover rights or status changes.
      IF meta->>'coverAssetId' IS NOT NULL THEN
        PERFORM 1 FROM canon.quest_visual_assets WHERE id=(meta->>'coverAssetId')::uuid FOR SHARE;
      END IF;
      before_preview:=canon.catalog_projection_v1(r.source_draft_id,r.source_revision,r.id,
        meta->>'slug','private-preview',meta->>'publicTeaser',(meta->>'coverAssetId')::uuid,meta->'publicTrailer');
      IF before_preview->>'fingerprint' IS DISTINCT FROM meta->>'approvedFingerprint' THEN
        before_preview:=NULL;
      END IF;
    END IF;
  END IF;
  UPDATE canon.quest_releases SET document=p_document,engine_content_hash=p_new_hash
    WHERE id=r.id;
  IF before_preview IS NOT NULL THEN
    after_preview:=canon.catalog_projection_v1(r.source_draft_id,r.source_revision,r.id,
      meta->>'slug','private-preview',meta->>'publicTeaser',(meta->>'coverAssetId')::uuid,meta->'publicTrailer');
    IF after_preview IS NOT NULL AND after_preview->'entry'=before_preview->'entry'
       AND after_preview->>'fingerprint' IS NOT NULL THEN
      UPDATE canon.quest_drafts SET catalog_metadata=meta||jsonb_build_object(
        'approvedFingerprint',after_preview->>'fingerprint','generation',gen+1)
      WHERE id=r.source_draft_id AND catalog_metadata=meta;
    END IF;
  END IF;
  RETURN jsonb_build_object('kind','saved','releaseId',r.id,
     'revision',r.source_revision,'contentHash',p_new_hash);
END
$fn$;
revoke all on function public.sideworld_private_release_editor_save_v1(uuid,uuid,text,jsonb,text) from public,anon,authenticated;
grant execute on function public.sideworld_private_release_editor_save_v1(uuid,uuid,text,jsonb,text) to service_role;
commit;
