-- PROPOSAL ONLY. Run inside a reviewed transaction; never auto-apply.
CREATE OR REPLACE FUNCTION canon.sideworld_guard_release_v1()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  authored jsonb;
  current_revision integer;
  edited_document boolean;
  edited_hash boolean;
BEGIN
  IF TG_OP = 'DELETE' THEN
    RAISE EXCEPTION 'Quest release deletion is disabled';
  END IF;

  IF TG_OP = 'UPDATE' THEN
    -- Preserve release identity, provenance, ownership and creation timestamp.
    IF NEW.id IS DISTINCT FROM OLD.id
       OR NEW.source_draft_id IS DISTINCT FROM OLD.source_draft_id
       OR NEW.source_revision IS DISTINCT FROM OLD.source_revision
       OR NEW.created_by IS DISTINCT FROM OLD.created_by
       OR NEW.created_at IS DISTINCT FROM OLD.created_at THEN
      RAISE EXCEPTION 'Quest release identity and provenance are immutable';
    END IF;

    IF (OLD.visibility = 'retired' AND NEW.visibility <> 'retired')
       OR (OLD.visibility = 'published' AND NEW.visibility NOT IN ('published', 'retired')) THEN
      RAISE EXCEPTION 'Invalid release lifecycle transition';
    END IF;

    edited_document := NEW.document IS DISTINCT FROM OLD.document;
    edited_hash := NEW.engine_content_hash IS DISTINCT FROM OLD.engine_content_hash;

    IF edited_document OR edited_hash THEN
      -- Private QA may update its own content without forking another revision.
      -- A published or retired source can never be edited.
      IF OLD.visibility NOT IN ('private', 'private_qa')
         OR NEW.visibility IS DISTINCT FROM OLD.visibility THEN
        RAISE EXCEPTION 'Published or retired release content is immutable';
      END IF;
      IF edited_document IS DISTINCT FROM edited_hash THEN
        RAISE EXCEPTION 'Quest release content and source are immutable';
      END IF;

      -- A previous release remains playable but cannot be a second writer.
      -- Serialize the authority check with the existing source-draft lock.
      PERFORM 1 FROM canon.quest_drafts d
        WHERE d.id=NEW.source_draft_id FOR UPDATE;
      IF EXISTS(SELECT 1 FROM canon.quest_releases r
          WHERE r.source_draft_id=NEW.source_draft_id
            AND r.document->>'screenModelVersion'='1' AND r.id<>OLD.id
            AND (OLD.document->>'screenModelVersion' IS DISTINCT FROM '1'
                 OR r.source_revision>OLD.source_revision)) THEN
        RAISE EXCEPTION 'Historical release is read-only; edit the authoritative release';
      END IF;
    END IF;

    -- Converting a legacy private release to canonical content transfers
    -- authoring authority. Serialize that transition with draft saves.
    IF OLD.document->>'screenModelVersion'='1'
       AND NEW.document->>'screenModelVersion' IS DISTINCT FROM '1' THEN
      RAISE EXCEPTION 'Canonical release authority cannot be removed by an edit';
    END IF;
    IF OLD.document->>'screenModelVersion' IS DISTINCT FROM '1'
       AND NEW.document->>'screenModelVersion'='1' THEN
      SELECT d.revision INTO current_revision FROM canon.quest_drafts d
      WHERE d.id=NEW.source_draft_id FOR UPDATE;
      IF NOT FOUND OR current_revision IS DISTINCT FROM NEW.source_revision THEN
        RAISE EXCEPTION 'Canonical release must use the current draft revision';
      END IF;
      IF EXISTS(SELECT 1 FROM canon.quest_releases r
        WHERE r.source_draft_id=NEW.source_draft_id AND r.id<>OLD.id
          AND r.document->>'screenModelVersion'='1') THEN
        RAISE EXCEPTION 'An authoritative canonical release already exists';
      END IF;
    END IF;
    NEW.updated_at := now();
    RETURN NEW;
  END IF;

  -- Serialize first release creation (including both private/QA RPCs)
  -- with the existing draft save lock. Legacy history and exact-revision
  -- ON CONFLICT replays remain supported; do not allow a new stale authority.
  SELECT d.revision INTO current_revision FROM canon.quest_drafts d
  WHERE d.id=NEW.source_draft_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Release source draft unavailable'; END IF;
  IF NOT EXISTS(SELECT 1 FROM canon.quest_releases r
      WHERE r.source_draft_id=NEW.source_draft_id AND r.source_revision=NEW.source_revision) THEN
    IF EXISTS(SELECT 1 FROM canon.quest_releases r
      WHERE r.source_draft_id=NEW.source_draft_id AND r.document->>'screenModelVersion'='1') THEN
      -- The only successor path is a transactionally prepared private reviewed
      -- snapshot. The reserved blocking diagnostic is inserted by the service-only
      -- fork function below; ordinary release-create RPCs reject error diagnostics,
      -- and the existing draft-save guard forbids writing a new historical draft.
      IF NEW.document->>'screenModelVersion' IS DISTINCT FROM '1'
        OR NEW.visibility IS DISTINCT FROM 'private'
        OR current_revision IS DISTINCT FROM NEW.source_revision
        OR NOT EXISTS (
          SELECT 1 FROM canon.quest_releases prior
          JOIN canon.quest_draft_revisions authored_next
            ON authored_next.draft_id=prior.source_draft_id
           AND authored_next.revision=NEW.source_revision
          WHERE prior.source_draft_id=NEW.source_draft_id
            AND prior.source_revision=NEW.source_revision-1
            AND prior.document->>'screenModelVersion'='1'
            AND prior.visibility IN ('private','private_qa')
            AND NOT EXISTS (SELECT 1 FROM canon.quest_releases later
              WHERE later.source_draft_id=prior.source_draft_id AND later.source_revision>prior.source_revision)
            AND authored_next.edited_by=NEW.created_by
            AND authored_next.document=NEW.document
            AND authored_next.diagnostics=jsonb_build_array(jsonb_build_object(
              'severity','error','code','REVIEWED_PRIVATE_FORK_ONLY',
              'message','Frozen reviewed fork snapshot; use its authoritative private release.',
              'sourceReleaseId',prior.id::text,'sourceHash',prior.engine_content_hash,
              'targetHash',NEW.engine_content_hash))
        ) THEN
        RAISE EXCEPTION 'An authoritative canonical release already exists';
      END IF;
    END IF;
    IF NEW.document->>'screenModelVersion'='1'
       AND current_revision IS DISTINCT FROM NEW.source_revision THEN
      RAISE EXCEPTION 'Canonical release must use the current draft revision';
    END IF;
  END IF;

  -- Keep exact-copy-on-create semantics to protect initial release provenance.
  SELECT r.document INTO authored
  FROM canon.quest_draft_revisions AS r
  WHERE r.draft_id = NEW.source_draft_id
    AND r.revision = NEW.source_revision;

  IF authored IS NULL OR authored IS DISTINCT FROM NEW.document THEN
    RAISE EXCEPTION 'Release must be a frozen copy of the exact Studio revision';
  END IF;
  RETURN NEW;
END
$function$;

-- Server-side Studio validates the entire typed Scene Screens document and
-- computes both stable engine hashes. DB independently enforces identity,
-- protected gameplay, inherited media and atomic source succession.
CREATE FUNCTION public.sideworld_scene_release_fork_reviewed_v1(
 p_actor uuid,p_release uuid,p_expected_revision integer,p_expected_hash text,
 p_document jsonb,p_new_hash text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE r canon.quest_releases; d canon.quest_drafts;
 next_revision integer; new_id uuid; source_puzzles jsonb; candidate_puzzles jsonb;
BEGIN
 IF p_actor IS NULL OR NOT EXISTS(SELECT 1 FROM shared.user_roles
   WHERE user_id=p_actor AND role::text IN ('OWNER','ADMIN')) THEN
   RETURN jsonb_build_object('kind','unavailable'); END IF;
 IF p_release IS NULL OR p_expected_revision IS NULL OR p_expected_revision<1
   OR p_expected_hash IS NULL OR p_expected_hash !~ '^[0-9a-f]{64}$'
   OR p_new_hash IS NULL OR p_new_hash !~ '^[0-9a-f]{64}$' OR p_new_hash=p_expected_hash
   OR jsonb_typeof(p_document) IS DISTINCT FROM 'object'
   OR pg_column_size(p_document)>250000
   OR p_document->>'contractVersion' IS DISTINCT FROM '1'
   OR p_document->>'screenModelVersion' IS DISTINCT FROM '1'
   OR jsonb_typeof(p_document->'scenes') IS DISTINCT FROM 'array'
   OR jsonb_typeof(p_document->'portraitRefs') IS DISTINCT FROM 'array'
   OR jsonb_typeof(p_document->'answerKey') IS DISTINCT FROM 'object'
 THEN RETURN jsonb_build_object('kind','invalid'); END IF;
 -- Match the existing release editor's source-release then parent-row locking.
 SELECT * INTO r FROM canon.quest_releases WHERE id=p_release FOR UPDATE;
 IF NOT FOUND THEN RETURN jsonb_build_object('kind','unavailable'); END IF;
 SELECT * INTO d FROM canon.quest_drafts WHERE id=r.source_draft_id FOR UPDATE;
 IF NOT FOUND OR d.status<>'draft' OR d.revision IS DISTINCT FROM p_expected_revision
   OR r.source_revision IS DISTINCT FROM p_expected_revision
   OR r.engine_content_hash IS DISTINCT FROM p_expected_hash
   OR r.document->>'screenModelVersion' IS DISTINCT FROM '1'
   OR r.visibility NOT IN ('private','private_qa')
   OR EXISTS(SELECT 1 FROM canon.quest_releases q WHERE q.source_draft_id=d.id AND q.source_revision>r.source_revision)
 THEN RETURN jsonb_build_object('kind','conflict'); END IF;
 IF r.document->'scope'->>'universeId' IS DISTINCT FROM d.universe_id::text
   OR r.document->'scope'->>'franchiseId' IS DISTINCT FROM d.franchise_id::text
   OR r.document->'scope'->>'seriesId' IS DISTINCT FROM d.series_id::text
   OR r.document->'scope'->>'cityId' IS DISTINCT FROM d.city_id::text
   OR (p_document-'scenes'-'portraitRefs'-'synopsis'-'objective') IS DISTINCT FROM
      (r.document-'scenes'-'portraitRefs'-'synopsis'-'objective')
 THEN RETURN jsonb_build_object('kind','protected_content'); END IF;
 -- Exact protected puzzle/navigation screen sequence, including scene and
 -- location binding, all options/media/answers (answerKey is protected above).
 SELECT coalesce(jsonb_agg(jsonb_build_object('sceneId',s.v->'id','locationId',s.v->'locationId','screen',x.v)
       ORDER BY s.n,x.n),'[]'::jsonb) INTO source_puzzles
 FROM jsonb_array_elements(r.document->'scenes') WITH ORDINALITY s(v,n)
 CROSS JOIN LATERAL jsonb_array_elements(s.v->'screens') WITH ORDINALITY x(v,n)
 WHERE x.v->>'kind' IN ('puzzle','navigation');
 SELECT coalesce(jsonb_agg(jsonb_build_object('sceneId',s.v->'id','locationId',s.v->'locationId','screen',x.v)
       ORDER BY s.n,x.n),'[]'::jsonb) INTO candidate_puzzles
 FROM jsonb_array_elements(p_document->'scenes') WITH ORDINALITY s(v,n)
 CROSS JOIN LATERAL jsonb_array_elements(s.v->'screens') WITH ORDINALITY x(v,n)
 WHERE x.v->>'kind' IN ('puzzle','navigation');
 IF source_puzzles IS DISTINCT FROM candidate_puzzles OR source_puzzles='[]'::jsonb
 THEN RETURN jsonb_build_object('kind','protected_gameplay'); END IF;
 IF EXISTS(SELECT 1 FROM canon.quest_visual_bindings WHERE release_id=r.id)
 THEN RETURN jsonb_build_object('kind','legacy_bindings'); END IF;
 -- No new/foreign media pin or substituted option/role in the reviewed fork.
 -- New artwork can be registered only through existing reviewed media workflow.
 IF EXISTS (
  SELECT 1 FROM (
   SELECT jsonb_path_query(p_document,'$.scenes[*].screens[*].media[*]') ref
   UNION ALL SELECT jsonb_path_query(p_document,'$.scenes[*].screens[*].messages[*].media[*]') ref
  ) pins WHERE NOT EXISTS (
   SELECT 1 FROM (
    SELECT jsonb_path_query(r.document,'$.scenes[*].screens[*].media[*]') ref
    UNION ALL SELECT jsonb_path_query(r.document,'$.scenes[*].screens[*].messages[*].media[*]') ref
   ) prior WHERE prior.ref=pins.ref
  ) OR (SELECT count(*) FROM canon.quest_visual_assets a
   JOIN storage.objects o ON o.bucket_id=a.storage_bucket AND o.name=a.storage_path
   WHERE a.id::text=pins.ref->>'assetId' AND a.draft_id=d.id
    AND a.revision<=r.source_revision AND a.revision::text=pins.ref->>'sourceRevision'
    AND a.source_sha256=pins.ref->>'sourceSha256'
    AND a.approval_status='approved' AND a.approved_at IS NOT NULL
    AND a.mime_type='image/webp' AND nullif(trim(a.rights_note),'') IS NOT NULL
    AND EXISTS(SELECT 1 FROM jsonb_array_elements(pins.ref->'editorialReferences') e
      WHERE e->>'briefId'=a.brief_id))<>1
 ) THEN RETURN jsonb_build_object('kind','media_unavailable'); END IF;
 -- Hero media is not a full ScreenMedia pin; require exact same source screen
 -- and hero descriptor and a live approved same-draft registry row.
 IF EXISTS (
  SELECT 1 FROM jsonb_array_elements(p_document->'scenes') s
  CROSS JOIN LATERAL jsonb_array_elements(s->'screens') x
  WHERE x->'hero'->>'mode'='asset' AND (
   NOT EXISTS(SELECT 1 FROM jsonb_array_elements(r.document->'scenes') os
     CROSS JOIN LATERAL jsonb_array_elements(os->'screens') ox
     WHERE os->>'id'=s->>'id' AND ox->>'id'=x->>'id' AND ox->'hero'=x->'hero')
   OR NOT EXISTS(SELECT 1 FROM canon.quest_visual_assets a
    JOIN storage.objects o ON o.bucket_id=a.storage_bucket AND o.name=a.storage_path
    WHERE a.id::text=x->'hero'->>'assetId' AND a.draft_id=d.id AND a.revision<=r.source_revision
     AND a.approval_status='approved' AND a.approved_at IS NOT NULL
     AND a.mime_type='image/webp' AND nullif(trim(a.rights_note),'') IS NOT NULL)
  )
 ) THEN RETURN jsonb_build_object('kind','hero_unavailable'); END IF;
 IF EXISTS(SELECT 1 FROM jsonb_array_elements(r.document->'portraitRefs') p
   WHERE NOT EXISTS(SELECT 1 FROM jsonb_array_elements(p_document->'portraitRefs') q WHERE q=p))
 OR EXISTS(SELECT 1 FROM jsonb_array_elements(p_document->'portraitRefs') p
  WHERE NOT EXISTS(SELECT 1 FROM canon.character_visual_assets a
   JOIN canon.characters c ON c.id=a.character_id
   JOIN storage.objects o ON o.bucket_id=a.storage_bucket AND o.name=a.storage_path
   WHERE a.id::text=p->>'assetId' AND a.character_id::text=p->>'characterId'
    AND a.visual_version::text=p->>'visualVersion' AND a.source_sha256=p->>'sha256'
    AND c.franchise_id=d.franchise_id AND c.canon_status='approved'
    AND a.approval_status='approved' AND a.approved_at IS NOT NULL
    AND nullif(trim(a.rights_note),'') IS NOT NULL))
 THEN RETURN jsonb_build_object('kind','portrait_unavailable'); END IF;
 next_revision:=r.source_revision+1;
 -- No release exists at this revision and ordinary creators cannot use this
 -- release-blocked provenance snapshot. All writes commit or roll back together.
 INSERT INTO canon.quest_draft_revisions(draft_id,revision,document,diagnostics,edited_by)
 VALUES(d.id,next_revision,p_document,jsonb_build_array(jsonb_build_object(
   'severity','error','code','REVIEWED_PRIVATE_FORK_ONLY',
   'message','Frozen reviewed fork snapshot; use its authoritative private release.',
   'sourceReleaseId',r.id::text,'sourceHash',r.engine_content_hash,'targetHash',p_new_hash)),p_actor);
 UPDATE canon.quest_drafts SET revision=next_revision,updated_at=now() WHERE id=d.id;
 INSERT INTO canon.quest_releases(source_draft_id,source_revision,document,engine_content_hash,visibility,created_by)
 VALUES(d.id,next_revision,p_document,p_new_hash,'private',p_actor) RETURNING id INTO new_id;
 RETURN jsonb_build_object('kind','created','releaseId',new_id,'revision',next_revision,'contentHash',p_new_hash);
END $$;
REVOKE ALL ON FUNCTION public.sideworld_scene_release_fork_reviewed_v1(uuid,uuid,integer,text,jsonb,text) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.sideworld_scene_release_fork_reviewed_v1(uuid,uuid,integer,text,jsonb,text) TO service_role;
