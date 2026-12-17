-- Disposable transaction: all sequential mutations and assertions are rolled back.
BEGIN;
CREATE FUNCTION canon.approval_test_delay_save() RETURNS trigger LANGUAGE plpgsql AS $delay$
BEGIN PERFORM pg_sleep(4); RETURN NEW; END
$delay$;
DO $qa$
DECLARE c jsonb; d jsonb; r jsonb; result jsonb; a uuid; target uuid; other jsonb;
BEGIN
 IF has_function_privilege('anon','public.sideworld_private_authoring_approved_save_v1(jsonb,jsonb)','EXECUTE')
 OR has_function_privilege('authenticated','public.sideworld_private_authoring_approved_save_v1(jsonb,jsonb)','EXECUTE')
 OR NOT has_function_privilege('service_role','public.sideworld_private_authoring_approved_save_v1(jsonb,jsonb)','EXECUTE')
 OR NOT (SELECT relrowsecurity FROM pg_class WHERE oid='canon.authoring_approval_receipts'::regclass)
 THEN RAISE EXCEPTION 'approval RPC ACL/RLS violation'; END IF;
 IF EXISTS (SELECT 1 FROM unnest(ARRAY['anon','authenticated','service_role']) u(role_name)
 CROSS JOIN unnest(ARRAY['SELECT','INSERT','UPDATE','DELETE','TRUNCATE','REFERENCES','TRIGGER']) p(privilege_name)
 WHERE has_table_privilege(u.role_name,'canon.authoring_approval_receipts',p.privilege_name))
 THEN RAISE EXCEPTION 'direct receipt grants present'; END IF;

 c:=canon.approval_test_claims(1,1,'a','b'); d:=canon.approval_test_document(1,'after');
 a:=(c#>>'{proposal,actorId}')::uuid; target:=(c#>>'{proposal,releaseId}')::uuid;
 IF public.sideworld_private_authoring_approved_save_v1(NULL,d)->>'kind' IS DISTINCT FROM 'invalid'
 OR public.sideworld_private_authoring_approved_save_v1(c||'{"unexpected":true}',d)->>'kind' IS DISTINCT FROM 'invalid'
 OR public.sideworld_private_authoring_approved_save_v1(jsonb_set(c,'{proposal,revision}','null'),d)->>'kind' IS DISTINCT FROM 'invalid'
 OR public.sideworld_private_authoring_approved_save_v1(jsonb_set(c,'{proposal,actorId}','"00000000-0000-4000-8000-000000000001"'),d)->>'kind' IS DISTINCT FROM 'unavailable'
 OR public.sideworld_private_authoring_approved_save_v1(jsonb_set(c,'{proposal,scope,city}','"wrong-city"'),d)->>'kind' IS DISTINCT FROM 'unavailable'
 OR public.sideworld_private_authoring_approved_save_v1(c,jsonb_set(d,'{scope,cityId}','"00000000-0000-4000-8000-000000000001"'))->>'kind' IS DISTINCT FROM 'unavailable'
 OR public.sideworld_private_authoring_approved_save_v1(jsonb_set(c,'{proposal,baseHash}',to_jsonb(repeat('d',64))),d)->>'kind' IS DISTINCT FROM 'conflict'
 OR public.sideworld_private_authoring_approved_save_v1(c||jsonb_build_object('issuedAt',1,'expiresAt',601),d)->>'kind' IS DISTINCT FROM 'approval_expired'
 OR public.sideworld_private_authoring_approved_save_v1(c,canon.approval_test_document(1,'before'))->>'kind' IS DISTINCT FROM 'invalid'
 THEN RAISE EXCEPTION 'invalid, unauthorized, stale, expired, or no-op request accepted'; END IF;
 IF EXISTS (SELECT 1 FROM canon.authoring_approval_receipts) THEN RAISE EXCEPTION 'failed request consumed approval'; END IF;
 -- Simulate an additional delay inside the existing editor; expiry after its
 -- internal write must also abort the mutation. This trigger is fixture-only.
 CREATE TRIGGER fixture_approval_delay BEFORE UPDATE ON canon.quest_releases
 FOR EACH ROW EXECUTE FUNCTION canon.approval_test_delay_save();
 other:=c||jsonb_build_object('issuedAt',floor(extract(epoch from clock_timestamp()))::bigint-1,
   'expiresAt',floor(extract(epoch from clock_timestamp()))::bigint+3);
 BEGIN
   PERFORM public.sideworld_private_authoring_approved_save_v1(other,d);
   RAISE EXCEPTION 'expected expiry during delegated save';
 EXCEPTION WHEN raise_exception THEN
   IF SQLERRM<>'Approval expired during canonical save' THEN RAISE; END IF;
 END;
 DROP TRIGGER fixture_approval_delay ON canon.quest_releases;
 IF NOT EXISTS(SELECT 1 FROM canon.quest_releases WHERE id=target AND engine_content_hash=repeat('a',64))
 OR EXISTS(SELECT 1 FROM canon.authoring_approval_receipts) THEN RAISE EXCEPTION 'late expiry left a mutation'; END IF;
 -- Force the receipt insert to fail AFTER the canonical save. A subtransaction must undo both.
 ALTER TABLE canon.authoring_approval_receipts ADD CONSTRAINT fixture_force_receipt_failure CHECK (approval_id<>'ab900000-0000-4000-8000-000000000001');
 BEGIN
   PERFORM public.sideworld_private_authoring_approved_save_v1(c,d);
   RAISE EXCEPTION 'expected receipt failure';
 EXCEPTION WHEN check_violation THEN NULL;
 END;
 ALTER TABLE canon.authoring_approval_receipts DROP CONSTRAINT fixture_force_receipt_failure;
 IF NOT EXISTS(SELECT 1 FROM canon.quest_releases WHERE id=target AND engine_content_hash=repeat('a',64) AND document->>'synopsis'='before')
 OR EXISTS(SELECT 1 FROM canon.authoring_approval_receipts) THEN RAISE EXCEPTION 'failed receipt left a mutation'; END IF;
 result:=public.sideworld_private_authoring_approved_save_v1(c,d);
 IF result->>'kind' IS DISTINCT FROM 'saved' OR result->>'contentHash' IS DISTINCT FROM repeat('b',64)
 OR NOT EXISTS(SELECT 1 FROM canon.authoring_approval_receipts WHERE approval_id=(c->>'approvalId')::uuid)
 THEN RAISE EXCEPTION 'approved write not atomically recorded: %',result; END IF;
 IF public.sideworld_private_authoring_approved_save_v1(c,d)->>'kind' IS DISTINCT FROM 'approval_consumed'
 OR public.sideworld_private_authoring_approved_save_v1(c,d||'{"synopsis":"tampered"}')->>'kind' IS DISTINCT FROM 'approval_conflict'
 OR public.sideworld_private_authoring_approved_save_v1(canon.approval_test_claims(1,2,'a','b'),canon.approval_test_document(2,'after'))->>'kind' IS DISTINCT FROM 'approval_conflict'
 THEN RAISE EXCEPTION 'nonce replay/binding rejected incorrectly'; END IF;
 -- B → A is separately approved rollback. Original nonce remains spent even with original hash restored.
 r:=canon.approval_test_claims(2,1,'b','a','rollback_quest_structure');
 result:=public.sideworld_private_authoring_approved_save_v1(r,canon.approval_test_document(1,'before'));
 IF result->>'kind' IS DISTINCT FROM 'saved' THEN RAISE EXCEPTION 'rollback not saved: %',result; END IF;
 result:=public.sideworld_private_authoring_approved_save_v1(c,d);
 IF result->>'kind' IS DISTINCT FROM 'approval_consumed'
 OR NOT EXISTS(SELECT 1 FROM canon.quest_releases WHERE id=target AND engine_content_hash=repeat('a',64) AND document->>'synopsis'='before')
 OR (SELECT count(*) FROM canon.authoring_approval_receipts)<>2 THEN RAISE EXCEPTION 'ABA replay or rollback failure'; END IF;

 -- A real reviewed fork must make previously approved old authority unavailable.
 other:=canon.approval_test_claims(3,2,'a','b','commit_quest_structure');
 result:=public.sideworld_scene_release_fork_reviewed_v1(a,(other#>>'{proposal,releaseId}')::uuid,1,
   repeat('a',64),canon.approval_test_document(2,'forked'),repeat('d',64));
 IF result->>'kind' IS DISTINCT FROM 'created' THEN RAISE EXCEPTION 'fixture reviewed fork failed: %',result; END IF;
 result:=public.sideworld_private_authoring_approved_save_v1(other,canon.approval_test_document(2,'after'));
 IF result->>'kind' IS DISTINCT FROM 'conflict'
 OR (SELECT count(*) FROM canon.authoring_approval_receipts)<>2 THEN RAISE EXCEPTION 'superseded approval consumed or written'; END IF;
END
$qa$;
ROLLBACK;
