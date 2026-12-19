-- DISPOSABLE CI / rollback-only; assumes baseline synthetic setup, catalog
-- proposal and exact read-only production function snapshot in this transaction.
INSERT INTO canon.quest_drafts(id,universe_id,franchise_id,series_id,city_id,created_by,request_key,input_snapshot,status,revision)
SELECT 'ab600000-0000-4000-8000-000000000006',universe_id,franchise_id,series_id,city_id,created_by,
 'ab700000-0000-4000-8000-000000000006','{"brief":{"durationMinutes":60,"difficulty":"moderate"}}','draft',1
FROM canon.quest_drafts WHERE id='ab600000-0000-4000-8000-000000000001';
INSERT INTO canon.quest_draft_revisions(draft_id,revision,document,diagnostics,edited_by)
SELECT 'ab600000-0000-4000-8000-000000000006',revision,document||jsonb_build_object('title','Synthetic approval catalog quest'),diagnostics,edited_by
FROM canon.quest_draft_revisions WHERE draft_id='ab600000-0000-4000-8000-000000000001' AND revision=1;
INSERT INTO canon.quest_releases(id,source_draft_id,source_revision,document,engine_content_hash,visibility,created_by)
SELECT 'ab800000-0000-4000-8000-000000000006',draft_id,revision,document,repeat('a',64),'private',edited_by
FROM canon.quest_draft_revisions WHERE draft_id='ab600000-0000-4000-8000-000000000006' AND revision=1;
DO $test$
DECLARE
 actor uuid:='ab100000-0000-4000-8000-000000000001';
 draft uuid:='ab600000-0000-4000-8000-000000000006';
 release uuid:='ab800000-0000-4000-8000-000000000006';
 slug text:='sw-approval-catalog-compat-fixture';
 teaser text:='Reviewed public summary';
 initial_projection jsonb; next_projection jsonb; before_meta jsonb; after_meta jsonb;
 claims jsonb; candidate jsonb; outcome jsonb; failed_claims jsonb; changed_claims jsonb; changed_candidate jsonb; stale_meta jsonb;
BEGIN
 -- Establish a valid approval using the existing canonical catalog RPCs.
 initial_projection:=public.sideworld_catalog_preview_v1(actor,draft,1,release,slug,'private-preview',teaser)->'candidate';
 IF initial_projection->>'fingerprint' IS NULL THEN RAISE EXCEPTION 'Catalog fixture preview failed'; END IF;
 outcome:=public.sideworld_catalog_commit_v1(actor,draft,1,release,slug,'private-preview',teaser,0,initial_projection->>'fingerprint');
 IF outcome->>'kind' IS DISTINCT FROM 'committed' THEN RAISE EXCEPTION 'Catalog fixture commit failed: %',outcome; END IF;
 SELECT catalog_metadata INTO before_meta FROM canon.quest_drafts WHERE id=draft;
 IF public.sideworld_catalog_resolve_v1(actor,slug) IS DISTINCT FROM release THEN RAISE EXCEPTION 'Catalog did not resolve approved release'; END IF;
 claims:=jsonb_set(canon.approval_test_claims(100,6,'a','b'),'{proposal,requesterId}','"founder-authoring"'::jsonb);
 candidate:=canon.approval_test_document(6,'Private story change only');
 outcome:=public.sideworld_private_authoring_approved_save_v1(claims,candidate);
 IF outcome->>'kind' IS DISTINCT FROM 'saved' THEN RAISE EXCEPTION 'Production delegate failed: %',outcome; END IF;
 SELECT catalog_metadata INTO after_meta FROM canon.quest_drafts WHERE id=draft;
 next_projection:=canon.catalog_projection_v1(draft,1,release,slug,'private-preview',teaser,NULL,NULL);
 IF next_projection->'entry' IS DISTINCT FROM initial_projection->'entry'
 OR next_projection->>'fingerprint' IS NOT DISTINCT FROM initial_projection->>'fingerprint'
 OR after_meta->>'approvedFingerprint' IS DISTINCT FROM next_projection->>'fingerprint'
 OR (after_meta->>'generation')::bigint IS DISTINCT FROM (before_meta->>'generation')::bigint+1
 OR (after_meta-ARRAY['approvedFingerprint','generation']) IS DISTINCT FROM (before_meta-ARRAY['approvedFingerprint','generation'])
 OR public.sideworld_catalog_resolve_v1(actor,slug) IS DISTINCT FROM release
 OR NOT EXISTS (SELECT 1 FROM canon.authoring_approval_receipts WHERE approval_id=(claims->>'approvalId')::uuid)
 THEN RAISE EXCEPTION 'Unchanged public projection was not carried forward atomically'; END IF;
 IF public.sideworld_private_authoring_approved_save_v1(claims,candidate)->>'kind' IS DISTINCT FROM 'approval_consumed'
 OR (SELECT catalog_metadata FROM canon.quest_drafts WHERE id=draft) IS DISTINCT FROM after_meta
 THEN RAISE EXCEPTION 'Replay changed catalog generation'; END IF;

 -- Force failure AFTER the production delegate would update release AND
 -- catalog metadata. The outer transaction must roll back all three effects.
 failed_claims:=jsonb_set(canon.approval_test_claims(101,6,'b','c'),'{proposal,requesterId}','"founder-authoring"'::jsonb);
 ALTER TABLE canon.authoring_approval_receipts ADD CONSTRAINT fixture_catalog_receipt_failure CHECK (approval_id<>'ab900000-0000-4000-8000-000000000101');
 BEGIN
  PERFORM public.sideworld_private_authoring_approved_save_v1(failed_claims,canon.approval_test_document(6,'Uncommitted private change'));
  RAISE EXCEPTION 'Expected receipt insert failure';
 EXCEPTION WHEN check_violation THEN NULL;
 END;
 ALTER TABLE canon.authoring_approval_receipts DROP CONSTRAINT fixture_catalog_receipt_failure;
 IF (SELECT catalog_metadata FROM canon.quest_drafts WHERE id=draft) IS DISTINCT FROM after_meta
 OR NOT EXISTS (SELECT 1 FROM canon.quest_releases WHERE id=release AND engine_content_hash=repeat('b',64) AND document=candidate)
 OR EXISTS (SELECT 1 FROM canon.authoring_approval_receipts WHERE approval_id=(failed_claims->>'approvalId')::uuid)
 THEN RAISE EXCEPTION 'Receipt failure did not roll back release and catalog metadata'; END IF;

 -- If a public-facing field changes, the private save may proceed, but the
 -- old catalog approval must not be silently refreshed or resolve the entry.
 changed_claims:=jsonb_set(canon.approval_test_claims(102,6,'b','c'),'{proposal,requesterId}','"founder-authoring"'::jsonb);
 changed_candidate:=candidate||jsonb_build_object('title','Unreviewed public title');
 outcome:=public.sideworld_private_authoring_approved_save_v1(changed_claims,changed_candidate);
 IF outcome->>'kind' IS DISTINCT FROM 'saved'
 OR (SELECT catalog_metadata FROM canon.quest_drafts WHERE id=draft) IS DISTINCT FROM after_meta
 OR public.sideworld_catalog_resolve_v1(actor,slug) IS NOT NULL
 OR EXISTS(SELECT 1 FROM jsonb_array_elements(public.sideworld_catalog_list_v1(NULL,100)) j WHERE j->>'slug'=slug)
 THEN RAISE EXCEPTION 'Public projection change implicitly refreshed catalog approval'; END IF;
 stale_meta:=after_meta;
 claims:=jsonb_set(canon.approval_test_claims(103,6,'c','d'),'{proposal,requesterId}','"founder-authoring"'::jsonb);
 candidate:=changed_candidate||jsonb_build_object('synopsis','Another private change');
 outcome:=public.sideworld_private_authoring_approved_save_v1(claims,candidate);
 IF outcome->>'kind' IS DISTINCT FROM 'saved'
 OR (SELECT catalog_metadata FROM canon.quest_drafts WHERE id=draft) IS DISTINCT FROM stale_meta
 OR public.sideworld_catalog_resolve_v1(actor,slug) IS NOT NULL
 OR (SELECT count(*) FROM canon.authoring_approval_receipts)<>3
 THEN RAISE EXCEPTION 'Stale catalog approval was revived or receipt history diverged'; END IF;
 RAISE NOTICE 'PASS: exact production delegate/projection: carry-forward, replay, receipt rollback, changed/stale catalog gate';
END
$test$;
