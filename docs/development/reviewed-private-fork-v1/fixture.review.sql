-- Synthetic rows, caller MUST wrap in BEGIN / ROLLBACK on disposable DB.
insert into auth.users(id,instance_id,aud,role,email,raw_app_meta_data,raw_user_meta_data,created_at,updated_at)
values ('db100000-0000-4000-8000-000000000001','00000000-0000-0000-0000-000000000000',
  'authenticated','authenticated','sideworld-reviewed-fork-db-fixture@example.invalid',
  '{}'::jsonb,'{}'::jsonb,now(),now());

insert into universe.universes(id,slug,name,status,visibility)
values ('db200000-0000-4000-8000-000000000001','sw-reviewed-fork-db-fixture','Player SQL Fixture','draft','private');

insert into canon.franchises(id,universe_id,slug,name)
values ('db300000-0000-4000-8000-000000000001',
  'db200000-0000-4000-8000-000000000001','sw-reviewed-fork-db-fixture','Player SQL Fixture');

insert into canon.series(id,franchise_id,slug,name)
values ('db400000-0000-4000-8000-000000000001',
  'db300000-0000-4000-8000-000000000001','sw-reviewed-fork-db-fixture','Player SQL Fixture');

insert into geo.countries(code,name) values ('ZZ','Synthetic Player QA Country')
on conflict(code) do nothing;

insert into geo.cities(id,country_code,slug,name,timezone,default_locale)
values ('db500000-0000-4000-8000-000000000001','ZZ','sw-reviewed-fork-db-fixture','Synthetic Player City','UTC','en');


insert into shared.user_roles(user_id,role,created_by)
values ('db100000-0000-4000-8000-000000000001','OWNER','db100000-0000-4000-8000-000000000001');

insert into canon.quest_drafts(id,universe_id,franchise_id,series_id,city_id,created_by,request_key,input_snapshot,status,revision)
select format('db600000-0000-4000-8000-%s',lpad(n::text,12,'0'))::uuid,
 'db200000-0000-4000-8000-000000000001','db300000-0000-4000-8000-000000000001',
 'db400000-0000-4000-8000-000000000001','db500000-0000-4000-8000-000000000001',
 'db100000-0000-4000-8000-000000000001',
 format('db700000-0000-4000-8000-%s',lpad(n::text,12,'0'))::uuid,'{}'::jsonb,'draft',1
from generate_series(1,5) n;

insert into canon.quest_draft_revisions(draft_id,revision,document,diagnostics,edited_by)
select d.id,1,jsonb_build_object('contractVersion',1,'scope',jsonb_build_object(
 'universeId',d.universe_id,'franchiseId',d.franchise_id,'seriesId',d.series_id,'cityId',d.city_id))
 || case when d.id='db600000-0000-4000-8000-000000000001' then '{}'::jsonb
         else '{"screenModelVersion":1}'::jsonb end,'[]'::jsonb,d.created_by
from canon.quest_drafts d where d.created_by='db100000-0000-4000-8000-000000000001';
DO $test$
DECLARE actor uuid:='db100000-0000-4000-8000-000000000001';
 draft uuid:='db600000-0000-4000-8000-000000000002';
 source_id uuid; target_id uuid; src jsonb; candidate jsonb; result jsonb;
BEGIN
 UPDATE canon.quest_draft_revisions SET document=document||'{"scenes":[{"id":"s1","locationId":"synthetic","screens":[{"kind":"navigation","id":"n1"},{"kind":"puzzle","id":"p1","puzzle":{"id":"p1"}}]}],"portraitRefs":[],"answerKey":{"p1":{"optionIds":["a"]}},"synopsis":"before"}'::jsonb
 WHERE draft_id=draft AND revision=1;
 SELECT document INTO src FROM canon.quest_draft_revisions WHERE draft_id=draft AND revision=1;
 result:=public.sideworld_player_qa_release_create_v1(actor,draft,1,repeat('a',64));
 IF result->>'kind'<>'created' THEN RAISE EXCEPTION 'source not created: %',result; END IF;
 source_id:=(result->>'releaseId')::uuid;
 candidate:=src||'{"synopsis":"reviewed"}'::jsonb;
 IF has_function_privilege('anon','public.sideworld_scene_release_fork_reviewed_v1(uuid,uuid,integer,text,jsonb,text)','EXECUTE')
 OR has_function_privilege('authenticated','public.sideworld_scene_release_fork_reviewed_v1(uuid,uuid,integer,text,jsonb,text)','EXECUTE')
 OR NOT has_function_privilege('service_role','public.sideworld_scene_release_fork_reviewed_v1(uuid,uuid,integer,text,jsonb,text)','EXECUTE')
 THEN RAISE EXCEPTION 'fork ACL incorrect'; END IF;
 result:=public.sideworld_scene_release_fork_reviewed_v1(NULL,source_id,1,repeat('a',64),candidate,repeat('b',64));
 IF result->>'kind'<>'unavailable' THEN RAISE EXCEPTION 'unauthorized fork accepted'; END IF;
 result:=public.sideworld_scene_release_fork_reviewed_v1(actor,source_id,1,repeat('c',64),candidate,repeat('b',64));
 IF result->>'kind'<>'conflict' THEN RAISE EXCEPTION 'stale hash accepted'; END IF;
 result:=public.sideworld_scene_release_fork_reviewed_v1(actor,source_id,1,repeat('a',64),candidate||'{"answerKey":{}}',repeat('b',64));
 IF result->>'kind'<>'protected_content' THEN RAISE EXCEPTION 'changed answers accepted'; END IF;
 result:=public.sideworld_scene_release_fork_reviewed_v1(actor,source_id,1,repeat('a',64),jsonb_set(candidate,'{scenes,0,screens,1,puzzle,id}','"tampered"'),repeat('b',64));
 IF result->>'kind'<>'protected_gameplay' THEN RAISE EXCEPTION 'changed puzzle accepted'; END IF;
 result:=public.sideworld_scene_release_fork_reviewed_v1(actor,source_id,1,repeat('a',64),jsonb_set(candidate,'{scenes,0,screens}',candidate#>'{scenes,0,screens}'||'[{"kind":"story","id":"fake","media":[{"assetId":"missing","sourceSha256":"bad"}]}]'::jsonb),repeat('b',64));
 IF result->>'kind'<>'media_unavailable' THEN RAISE EXCEPTION 'foreign media accepted: %',result; END IF;
 IF (SELECT revision FROM canon.quest_drafts WHERE id=draft)<>1
 OR (SELECT count(*) FROM canon.quest_draft_revisions WHERE draft_id=draft)<>1
 THEN RAISE EXCEPTION 'failed fork left partial state'; END IF;
 result:=public.sideworld_scene_release_fork_reviewed_v1(actor,source_id,1,repeat('a',64),candidate,repeat('b',64));
 IF result->>'kind'<>'created' OR result->>'revision'<>'2' THEN RAISE EXCEPTION 'fork refused: %',result; END IF;
 target_id:=(result->>'releaseId')::uuid;
 IF NOT EXISTS(SELECT 1 FROM canon.quest_releases WHERE id=source_id AND document=src AND engine_content_hash=repeat('a',64) AND visibility='private_qa')
 OR NOT EXISTS(SELECT 1 FROM canon.quest_releases WHERE id=target_id AND document=candidate AND engine_content_hash=repeat('b',64) AND visibility='private')
 OR NOT EXISTS(SELECT 1 FROM canon.quest_draft_revisions WHERE draft_id=draft AND revision=2 AND document=candidate)
 OR (SELECT revision FROM canon.quest_drafts WHERE id=draft)<>2
 THEN RAISE EXCEPTION 'fork state incorrect'; END IF;
 IF EXISTS(SELECT 1 FROM player.private_access WHERE release_id=target_id)
 OR EXISTS(SELECT 1 FROM player.qa_access WHERE release_id=target_id)
 THEN RAISE EXCEPTION 'access silently inherited'; END IF;
 result:=public.sideworld_player_private_access_set_v1(actor,target_id,actor,true);
 IF result->>'kind'<>'granted' THEN RAISE EXCEPTION 'existing real-user grant failed: %',result; END IF;
 result:=public.sideworld_scene_release_fork_reviewed_v1(actor,source_id,1,repeat('a',64),candidate,repeat('b',64));
 IF result->>'kind'<>'conflict' THEN RAISE EXCEPTION 'replay not rejected'; END IF;
 BEGIN
  PERFORM public.sideworld_private_release_editor_save_v1(actor,source_id,repeat('a',64),src||'{"synopsis":"historical tamper"}',repeat('c',64));
  RAISE EXCEPTION 'historical edit accepted';
 EXCEPTION WHEN OTHERS THEN
  IF SQLERRM NOT LIKE '%Historical release is read-only%' THEN RAISE; END IF;
 END;
 BEGIN
  PERFORM public.sideworld_quest_draft_save(draft,actor,2,candidate,'[]',NULL,'{}');
  RAISE EXCEPTION 'historical draft save accepted';
 EXCEPTION WHEN OTHERS THEN
  IF SQLERRM NOT LIKE '%historical draft is read-only%' THEN RAISE; END IF;
 END;
END $test$;
