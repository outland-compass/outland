-- Production migration version assigned by Supabase: 20261205214914.
-- Exact reviewed function definitions deployed on 2026-12-05 after explicit founder approval.
-- Deployment-specific ledger, content fingerprint and ACL assertions are deliberately
-- not replayed on other databases. See docs/development/quest-authority-v1/README.md.
CREATE OR REPLACE FUNCTION public.sideworld_quest_draft_save(p_id uuid, p_actor uuid, p_expected_revision integer, p_document jsonb, p_diagnostics jsonb, p_model text, p_usage jsonb)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare d canon.quest_drafts; n integer;
begin
 if not exists(select 1 from shared.user_roles where user_id=p_actor and role::text in ('OWNER','ADMIN')) then raise exception 'Admin required'; end if;
 select * into d from canon.quest_drafts where id=p_id for update;
 if not found or d.status='failed' or d.revision<>p_expected_revision then raise exception 'Draft changed; refresh before saving'; end if;
 -- Same parent row lock is used by the release guard. Never edit a historical
 -- draft once a canonical Scene Screens release exists (any visibility).
 if exists(select 1 from canon.quest_releases r where r.source_draft_id=d.id
           and r.document->>'screenModelVersion'='1') then
   raise exception 'Draft changed; historical draft is read-only; edit the authoritative release';
 end if;
 if pg_column_size(p_document)>250000 or jsonb_typeof(p_document)<>'object' or p_document->>'contractVersion' is distinct from '1' or jsonb_typeof(p_diagnostics)<>'array' then raise exception 'Invalid draft'; end if;
 if p_document->'scope'->>'universeId' is distinct from d.universe_id::text or p_document->'scope'->>'franchiseId' is distinct from d.franchise_id::text or p_document->'scope'->>'seriesId' is distinct from d.series_id::text or p_document->'scope'->>'cityId' is distinct from d.city_id::text then raise exception 'Scope mismatch'; end if;
 n:=d.revision+1;
 insert into canon.quest_draft_revisions(draft_id,revision,document,diagnostics,edited_by) values(d.id,n,p_document,p_diagnostics,p_actor);
 update canon.quest_drafts set status='draft',revision=n,model=coalesce(model,p_model),usage=case when d.revision=0 then p_usage else usage end,updated_at=now() where id=d.id;
 return n;
end $function$;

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

