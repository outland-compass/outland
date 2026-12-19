-- Synthetic rows, disposable CI only; never run on a linked stack.
insert into auth.users(id,instance_id,aud,role,email,raw_app_meta_data,raw_user_meta_data,created_at,updated_at)
values ('ab100000-0000-4000-8000-000000000001','00000000-0000-0000-0000-000000000000',
  'authenticated','authenticated','sideworld-approval-db-fixture@example.invalid',
  '{}'::jsonb,'{}'::jsonb,now(),now());

insert into universe.universes(id,slug,name,status,visibility)
values ('ab200000-0000-4000-8000-000000000001','sw-approval-db-fixture','Player SQL Fixture','draft','private');

insert into canon.franchises(id,universe_id,slug,name)
values ('ab300000-0000-4000-8000-000000000001',
  'ab200000-0000-4000-8000-000000000001','sw-approval-db-fixture','Player SQL Fixture');

insert into canon.series(id,franchise_id,slug,name)
values ('ab400000-0000-4000-8000-000000000001',
  'ab300000-0000-4000-8000-000000000001','sw-approval-db-fixture','Player SQL Fixture');

insert into geo.countries(code,name) values ('ZZ','Synthetic Player QA Country')
on conflict(code) do nothing;

insert into geo.cities(id,country_code,slug,name,timezone,default_locale)
values ('ab500000-0000-4000-8000-000000000001','ZZ','sw-approval-db-fixture','Synthetic Player City','UTC','en');


insert into shared.user_roles(user_id,role,created_by)
values ('ab100000-0000-4000-8000-000000000001','OWNER','ab100000-0000-4000-8000-000000000001');

insert into canon.quest_drafts(id,universe_id,franchise_id,series_id,city_id,created_by,request_key,input_snapshot,status,revision)
select format('ab600000-0000-4000-8000-%s',lpad(n::text,12,'0'))::uuid,
 'ab200000-0000-4000-8000-000000000001','ab300000-0000-4000-8000-000000000001',
 'ab400000-0000-4000-8000-000000000001','ab500000-0000-4000-8000-000000000001',
 'ab100000-0000-4000-8000-000000000001',
 format('ab700000-0000-4000-8000-%s',lpad(n::text,12,'0'))::uuid,'{}'::jsonb,'draft',1
from generate_series(1,5) n;

insert into canon.quest_draft_revisions(draft_id,revision,document,diagnostics,edited_by)
select d.id,1,jsonb_build_object('contractVersion',1,'scope',jsonb_build_object(
 'universeId',d.universe_id,'franchiseId',d.franchise_id,'seriesId',d.series_id,'cityId',d.city_id))
 || '{"screenModelVersion":1,"scenes":[{"id":"s1","locationId":"synthetic","screens":[{"kind":"navigation","id":"n1"},{"kind":"puzzle","id":"p1","puzzle":{"id":"p1"}}]}],"portraitRefs":[],"answerKey":{"p1":{"optionIds":["a"]}},"synopsis":"before"}'::jsonb,'[]'::jsonb,d.created_by
from canon.quest_drafts d where d.created_by='ab100000-0000-4000-8000-000000000001';

DO $setup$
DECLARE d record; result jsonb;
BEGIN
 FOR d IN SELECT id,created_by FROM canon.quest_drafts WHERE created_by='ab100000-0000-4000-8000-000000000001' LOOP
   result:=public.sideworld_player_qa_release_create_v1(d.created_by,d.id,1,repeat('a',64));
   IF result->>'kind' IS DISTINCT FROM 'created' THEN RAISE EXCEPTION 'Fixture release not created: %',result; END IF;
 END LOOP;
END
$setup$;
-- Helpers exist ONLY in disposable test database; no production install.
CREATE FUNCTION canon.approval_test_claims(n integer, target integer, base text, result text, op text DEFAULT 'commit_quest_copy')
RETURNS jsonb LANGUAGE sql AS $sql$
 SELECT jsonb_build_object('approvalId',format('ab900000-0000-4000-8000-%s',lpad(n::text,12,'0')),
 'keyId',repeat('e',64),'issuedAt',floor(extract(epoch from clock_timestamp()))::bigint-1,
 'expiresAt',floor(extract(epoch from clock_timestamp()))::bigint+540,
 'proposal',jsonb_build_object('domain','sideworld-founder-private-authoring-v1','audience','test:studio',
 'requesterId','agent-story','actorId',q.created_by,'policyDigest',repeat('f',64),
 'operation',op,'scope',jsonb_build_object('universe','sw-approval-db-fixture','franchise','sw-approval-db-fixture',
 'series','sw-approval-db-fixture','city','sw-approval-db-fixture'),
 'draftId',q.source_draft_id,'releaseId',q.id,'revision',q.source_revision,
 'baseHash',repeat(base,64),'resultHash',repeat(result,64),'operationDigest',repeat('c',64)))
 FROM canon.quest_releases q WHERE q.source_draft_id=format('ab600000-0000-4000-8000-%s',lpad(target::text,12,'0'))::uuid AND q.source_revision=1
$sql$;
CREATE FUNCTION canon.approval_test_document(target integer, synopsis text)
RETURNS jsonb LANGUAGE sql AS $sql$
 SELECT document || jsonb_build_object('synopsis',synopsis)
 FROM canon.quest_draft_revisions WHERE draft_id=format('ab600000-0000-4000-8000-%s',lpad(target::text,12,'0'))::uuid AND revision=1
$sql$;
