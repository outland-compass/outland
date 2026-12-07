-- Review only. NOT an applied migration. Run against the inspected baseline.
DO $baseline$
BEGIN
 IF (SELECT md5(prosrc) FROM pg_proc WHERE oid='canon.sideworld_guard_release_v1()'::regprocedure)
    IS DISTINCT FROM '4a7b614e3d474eef166f5351ecd33bb6' THEN
  RAISE EXCEPTION 'Unexpected release guard baseline; review before applying';
 END IF;
END
$baseline$;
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

      -- Approvals refer to the exact previous canonical content hash.
      -- A valid private content edit always invalidates all three approvals,
      -- even if the caller tries to carry or set timestamps in the same write.
      NEW.editorial_approved_at := NULL;
      NEW.field_verified_at := NULL;
      NEW.media_cleared_at := NULL;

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
      RAISE EXCEPTION 'An authoritative canonical release already exists';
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
