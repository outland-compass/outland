-- Run ONLY in the disposable database CI, immediately after the existing
-- verify-sideworld-quest-authority-concurrency.sh synthetic fixture.
-- The enclosing transaction applies the candidate function and rolls everything back.
DO $test$
DECLARE
 r canon.quest_releases%rowtype;
 rid uuid;
 before_hash text;
 before_doc jsonb;
 result jsonb;
BEGIN
 SELECT * INTO STRICT r FROM canon.quest_releases
 WHERE source_draft_id='da600000-0000-4000-8000-000000000004'::uuid
 AND source_revision=1;
 rid:=r.id;
 before_hash:=r.engine_content_hash;
 before_doc:=r.document;
 IF r.visibility <> 'private' THEN RAISE EXCEPTION 'Unexpected synthetic fixture'; END IF;
 -- Only privileged synthetic CI setup; not a production approval interface.
 UPDATE canon.quest_releases SET editorial_approved_at=now(),
 field_verified_at=now(),media_cleared_at=now() WHERE id=rid;
 UPDATE canon.quest_releases SET updated_at=now() WHERE id=rid;
 SELECT * INTO STRICT r FROM canon.quest_releases WHERE id=rid;
 IF r.editorial_approved_at IS NULL OR r.field_verified_at IS NULL OR r.media_cleared_at IS NULL THEN
  RAISE EXCEPTION 'No-content-change write unexpectedly invalidated approvals';
 END IF;
 result:=public.sideworld_private_release_editor_save_v1(
 'da100000-0000-4000-8000-000000000001'::uuid,rid,before_hash,
 before_doc||'{"ns06SyntheticEdit":true}'::jsonb,repeat('d',64));
 IF result->>'kind' IS DISTINCT FROM 'saved' THEN RAISE EXCEPTION 'Guarded CAS edit failed'; END IF;
 SELECT * INTO STRICT r FROM canon.quest_releases WHERE id=rid;
 IF r.engine_content_hash IS DISTINCT FROM repeat('d',64) OR
 r.document IS DISTINCT FROM before_doc||'{"ns06SyntheticEdit":true}'::jsonb OR
 r.editorial_approved_at IS NOT NULL OR r.field_verified_at IS NOT NULL OR r.media_cleared_at IS NOT NULL THEN
  RAISE EXCEPTION 'Valid edit did not atomically invalidate all approvals';
 END IF;
 result:=public.sideworld_private_release_editor_save_v1(
 'da100000-0000-4000-8000-000000000001'::uuid,rid,before_hash,
 before_doc||'{"staleSyntheticEdit":true}'::jsonb,repeat('e',64));
 IF result->>'kind' IS DISTINCT FROM 'conflict' THEN RAISE EXCEPTION 'Stale CAS accepted'; END IF;
 BEGIN
  UPDATE canon.quest_releases SET visibility='published',published_at=now() WHERE id=rid;
  RAISE EXCEPTION 'Publication allowed without renewed approvals';
 EXCEPTION WHEN check_violation THEN
  IF SQLERRM NOT LIKE '%sw_release_publication_gate%' THEN RAISE; END IF;
 END;
 -- Even explicit simultaneous timestamps may not survive a content change.
 UPDATE canon.quest_releases SET document=document||'{"simultaneousSyntheticEdit":true}'::jsonb,
 engine_content_hash=repeat('e',64),editorial_approved_at=now(),field_verified_at=now(),
 media_cleared_at=now() WHERE id=rid;
 SELECT * INTO STRICT r FROM canon.quest_releases WHERE id=rid;
 IF r.editorial_approved_at IS NOT NULL OR r.field_verified_at IS NOT NULL OR r.media_cleared_at IS NOT NULL THEN
  RAISE EXCEPTION 'Simultaneous approval survived content edit';
 END IF;
 RAISE NOTICE 'PASS: no-op preserves approvals, valid CAS invalidates all approvals, stale CAS denied, publication denied, simultaneous approval cleared';
END
$test$;
