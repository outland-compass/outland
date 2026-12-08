-- Restore prior function bodies; do not undo legitimate private content edits.
begin;
CREATE OR REPLACE FUNCTION public.sideworld_private_release_editor_save_v1(
  p_actor uuid, p_release uuid, p_expected_hash text,
  p_document jsonb, p_new_hash text
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $fn$
DECLARE r canon.quest_releases;
BEGIN
  IF p_actor IS NULL OR p_release IS NULL OR NOT EXISTS(
    SELECT 1 FROM shared.user_roles u WHERE u.user_id=p_actor
      AND u.role::text IN ('OWNER','ADMIN')
  ) THEN RETURN jsonb_build_object('kind','unavailable'); END IF;
  IF p_expected_hash IS NULL OR p_expected_hash !~ '^[0-9a-f]{64}$'
     OR p_new_hash IS NULL OR p_new_hash !~ '^[0-9a-f]{64}$'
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
  UPDATE canon.quest_releases SET document=p_document,engine_content_hash=p_new_hash
    WHERE id=r.id;
  RETURN jsonb_build_object('kind','saved','releaseId',r.id,
     'revision',r.source_revision,'contentHash',p_new_hash);
END
$fn$;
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

drop function public.sideworld_player_latest_approved_release_v1(uuid,uuid);
commit;
