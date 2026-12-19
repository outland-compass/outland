-- DISPOSABLE CI SNAPSHOT ONLY — not a migration and never apply to production.
-- Read-only pg_get_functiondef capture from current production on 2026-12-17.
-- Exact definition fingerprints: canonical save bda62d222fcf37a1590764cd4a3b1dcc; catalog projection 000fbb9ac695109dfa9e1d99a75e38ee.
-- These are existing production functions, not new runtime implementations.
CREATE OR REPLACE FUNCTION canon.catalog_projection_v1(p_draft uuid, p_revision integer, p_release uuid, p_slug text, p_status text, p_teaser text, p_cover uuid DEFAULT NULL::uuid, p_trailer jsonb DEFAULT NULL::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
declare d canon.quest_drafts; r canon.quest_releases; doc jsonb;
 city text; franchise text; series text; title text; teaser text; duration text; difficulty text;
 entry jsonb; fingerprint text; cover canon.quest_visual_assets;
begin
 if p_revision is null or p_revision<=0 or p_status is null
  or p_status not in ('coming-soon','private-preview')
  or p_slug is null or length(p_slug)>80 or p_slug !~ '^[a-z0-9]+(-[a-z0-9]+)*$'
  or p_slug ~ '^[a-f0-9]{8}(-[a-f0-9]{4}){3}-[a-f0-9]{12}$'
  or (p_status='coming-soon' and p_release is not null)
  or (p_status='private-preview' and p_release is null)
 then return null; end if;
 select * into d from canon.quest_drafts where id=p_draft and status='draft';
 if not found then return null; end if;
 if p_status='private-preview' then
  select * into r from canon.quest_releases where id=p_release and source_draft_id=d.id
   and source_revision=p_revision and visibility='private'
   and document->>'contractVersion'='1' and document->>'screenModelVersion'='1';
  if not found then return null; end if;
  doc:=r.document;
 else
  select v.document into doc from canon.quest_draft_revisions v
   where v.draft_id=d.id and v.revision=p_revision;
  if not found then return null; end if;
 end if;
 select c.name,f.name,s.name into city,franchise,series
 from geo.cities c cross join canon.franchises f cross join canon.series s
 where c.id=d.city_id and f.id=d.franchise_id and s.id=d.series_id and s.franchise_id=f.id;
 if not found then return null; end if;
 title:=btrim(doc->>'title');
 teaser:=btrim(coalesce(p_teaser,doc->>'synopsis'));
 duration:=d.input_snapshot#>>'{brief,durationMinutes}';
 difficulty:=btrim(d.input_snapshot#>>'{brief,difficulty}');
 -- Public copy must be deliberately reviewed, not simply considered safe because it is short.
 if title is null or length(title) not between 1 and 120 or teaser is null
  or length(teaser) not between 1 and 500 or city is null or length(city) not between 1 and 100
  or franchise is null or length(franchise) not between 1 and 100
  or series is null or length(series) not between 1 and 100
  or concat_ws(' ',title,teaser,city,franchise,series) ~ '[[:cntrl:]<>]'
  or concat_ws(' ',title,teaser,city,franchise,series) ~* '[a-f0-9]{8}(-[a-f0-9]{4}){3}-[a-f0-9]{12}'
 then return null; end if;
 if duration is not null and duration ~ '^[1-9][0-9]{0,2}$' then duration:=duration||' min'; else duration:=null; end if;
 if difficulty is null or difficulty not in ('easy','moderate','hard') then difficulty:=null; end if;
 entry:=jsonb_strip_nulls(jsonb_build_object('slug',p_slug,'status',p_status,'title',title,
  'city',city,'franchise',franchise,'series',series,'premise',teaser,'duration',duration,'difficulty',difficulty));
 if p_cover is not null then
  select * into cover from canon.quest_visual_assets
   where id=p_cover and draft_id=p_draft and visual_role='cover' and approval_status='approved';
  if not found then return null; end if;
  entry:=entry||jsonb_build_object('image','/api/public/catalog/cover/'||p_slug);
 end if;
 -- Public promotional video is optional, independently selected and reviewed.
 -- Store only the immutable public object reference and verified digest; never
 -- derive this from gameplay intro metadata without an explicit selection.
 if p_trailer is not null then
  if jsonb_typeof(p_trailer) is distinct from 'object' then return null; end if;
  if not (p_trailer ?& array['videoUrl','sha256'])
   or (p_trailer-array['videoUrl','sha256'])<>'{}'::jsonb
   or jsonb_typeof(p_trailer->'videoUrl') is distinct from 'string'
   or jsonb_typeof(p_trailer->'sha256') is distinct from 'string'
   or length(p_trailer->>'videoUrl')>2048
   or coalesce(p_trailer->>'videoUrl','') !~ '^https://[a-z0-9]+[.]public[.]blob[.]vercel-storage[.]com/[A-Za-z0-9_./%~-]+[.](mp4|webm)$'
   or coalesce(p_trailer->>'sha256','') !~ '^[a-f0-9]{64}$'
  then return null; end if;
  entry:=entry||jsonb_build_object('trailer',p_trailer->>'videoUrl');
 end if;
 fingerprint:=encode(sha256(convert_to(jsonb_build_object('entry',entry,'revision',p_revision,
   'draft',p_draft,'release',p_release,'engineHash',r.engine_content_hash,'trailer',p_trailer,'cover',case when p_cover is not null then jsonb_build_object('id',cover.id,'revision',cover.revision,'hash',cover.source_sha256,'bucket',cover.storage_bucket,'path',cover.storage_path,'mime',cover.mime_type,'rights',cover.rights_note,'approvedBy',cover.approved_by,'approvedAt',cover.approved_at) else null end)::text,'UTF8')),'hex');
 return jsonb_build_object('entry',entry,'fingerprint',fingerprint);
end $function$;
CREATE OR REPLACE FUNCTION public.sideworld_private_release_editor_save_v1(p_actor uuid, p_release uuid, p_expected_hash text, p_document jsonb, p_new_hash text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE r canon.quest_releases; meta jsonb; before_preview jsonb; after_preview jsonb; gen bigint;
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
      AND meta->>'generation' ~ '^[0-9]{1,18}$' THEN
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
$function$;
DO $snapshot$
BEGIN
 IF md5(pg_get_functiondef('canon.catalog_projection_v1(uuid,integer,uuid,text,text,text,uuid,jsonb)'::regprocedure)) IS DISTINCT FROM '000fbb9ac695109dfa9e1d99a75e38ee'
 OR md5(pg_get_functiondef('public.sideworld_private_release_editor_save_v1(uuid,uuid,text,jsonb,text)'::regprocedure)) IS DISTINCT FROM 'bda62d222fcf37a1590764cd4a3b1dcc'
 THEN RAISE EXCEPTION 'Production compatibility function snapshot mismatch'; END IF;
 IF has_function_privilege('anon','public.sideworld_private_release_editor_save_v1(uuid,uuid,text,jsonb,text)','EXECUTE')
 OR has_function_privilege('authenticated','public.sideworld_private_release_editor_save_v1(uuid,uuid,text,jsonb,text)','EXECUTE')
 OR NOT has_function_privilege('service_role','public.sideworld_private_release_editor_save_v1(uuid,uuid,text,jsonb,text)','EXECUTE')
 THEN RAISE EXCEPTION 'Unexpected delegate grants after snapshot overlay'; END IF;
END
$snapshot$;
