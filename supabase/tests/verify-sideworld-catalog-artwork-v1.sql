-- Disposable local integration test only. All fixture writes roll back.
begin;
-- Synthetic canonical fixtures only. No dependence on real city or release data.
insert into auth.users(id,instance_id,aud,role,email,raw_app_meta_data,raw_user_meta_data,created_at,updated_at)
values ('cc100000-0000-4000-8000-000000000001','00000000-0000-0000-0000-000000000000',
 'authenticated','authenticated','catalog-fixture@example.invalid','{}'::jsonb,'{}'::jsonb,now(),now());
insert into auth.users(id,instance_id,aud,role,email,raw_app_meta_data,raw_user_meta_data,created_at,updated_at)
values ('cc100000-0000-4000-8000-000000000002','00000000-0000-0000-0000-000000000000',
 'authenticated','authenticated','catalog-player-fixture@example.invalid','{}'::jsonb,'{}'::jsonb,now(),now());
insert into shared.user_roles(user_id,role,created_by) values
 ('cc100000-0000-4000-8000-000000000001','OWNER','cc100000-0000-4000-8000-000000000001');
insert into universe.universes(id,slug,name,status,visibility) values
 ('cc200000-0000-4000-8000-000000000001','sw-catalog-fixture','Catalog Fixture','draft','private');
insert into canon.franchises(id,universe_id,slug,name) values
 ('cc300000-0000-4000-8000-000000000001','cc200000-0000-4000-8000-000000000001','sw-catalog-fixture','Catalog Franchise');
insert into canon.series(id,franchise_id,slug,name) values
 ('cc400000-0000-4000-8000-000000000001','cc300000-0000-4000-8000-000000000001','sw-catalog-fixture','Catalog Series');
insert into geo.countries(code,name) values ('ZZ','Synthetic Country') on conflict(code) do nothing;
insert into geo.cities(id,country_code,slug,name,timezone,default_locale) values
 ('cc500000-0000-4000-8000-000000000001','ZZ','sw-catalog-fixture-a','Catalog City A','UTC','en'),
 ('cc500000-0000-4000-8000-000000000002','ZZ','sw-catalog-fixture-b','Catalog City B','UTC','en');
insert into canon.quest_drafts(id,universe_id,franchise_id,series_id,city_id,created_by,request_key,input_snapshot,status,revision) values
 ('cc600000-0000-4000-8000-000000000001','cc200000-0000-4000-8000-000000000001','cc300000-0000-4000-8000-000000000001','cc400000-0000-4000-8000-000000000001','cc500000-0000-4000-8000-000000000001','cc100000-0000-4000-8000-000000000001','cc700000-0000-4000-8000-000000000001','{"brief":{"durationMinutes":60,"difficulty":"moderate"}}','draft',1),
 ('cc600000-0000-4000-8000-000000000002','cc200000-0000-4000-8000-000000000001','cc300000-0000-4000-8000-000000000001','cc400000-0000-4000-8000-000000000001','cc500000-0000-4000-8000-000000000002','cc100000-0000-4000-8000-000000000001','cc700000-0000-4000-8000-000000000002','{"brief":{"durationMinutes":90,"difficulty":"easy"}}','draft',1);
insert into canon.quest_draft_revisions(draft_id,revision,document,diagnostics,edited_by) values
 ('cc600000-0000-4000-8000-000000000001',1,'{"contractVersion":"1","screenModelVersion":1,"title":"Catalog Quest A","synopsis":"Canonical public synopsis A","answerKey":{"private":"never return"}}','[]','cc100000-0000-4000-8000-000000000001'),
 ('cc600000-0000-4000-8000-000000000002',1,'{"contractVersion":"1","screenModelVersion":1,"title":"Catalog Quest B","synopsis":"Canonical public synopsis B","answerKey":{"private":"never return"}}','[]','cc100000-0000-4000-8000-000000000001');
insert into canon.quest_releases(id,source_draft_id,source_revision,document,engine_content_hash,visibility,created_by)
select 'cc800000-0000-4000-8000-000000000001',draft_id,revision,document,repeat('a',64),'private',edited_by
from canon.quest_draft_revisions where draft_id='cc600000-0000-4000-8000-000000000001' and revision=1;

insert into canon.quest_releases(id,source_draft_id,source_revision,document,engine_content_hash,visibility,created_by)
select 'cc800000-0000-4000-8000-000000000002',draft_id,revision,document,repeat('b',64),'private_qa',edited_by
from canon.quest_draft_revisions where draft_id='cc600000-0000-4000-8000-000000000002' and revision=1;

-- Storage rows below are metadata-only fixtures on the disposable database.
update canon.franchises set status='active' where id='cc300000-0000-4000-8000-000000000001';
do $art_test$
declare actor uuid:='cc100000-0000-4000-8000-000000000001'; a uuid:='cc600000-0000-4000-8000-000000000001';
 f uuid:='cc300000-0000-4000-8000-000000000001'; rel uuid:='cc800000-0000-4000-8000-000000000001';
 sha text:=repeat('b',64); slug text:='catalog-art-fixture'; fp text; art jsonb; res jsonb; listing jsonb; upload jsonb;
begin
 if has_function_privilege('anon','public.sideworld_catalog_art_v1(text,text)','EXECUTE')
 or has_function_privilege('authenticated','public.sideworld_catalog_art_editor_v1(uuid,uuid,text,boolean,jsonb,jsonb)','EXECUTE')
 then raise exception 'Client execute grant leaked'; end if;
 upload:=jsonb_build_object('sha256',sha,'width',1024,'height',1536,'sizeBytes',123456);
 if public.sideworld_catalog_art_editor_v1(gen_random_uuid(),f,'franchise-poster',true,null,upload)->>'kind'<>'forbidden' then raise exception 'Unauthorized write'; end if;
 if public.sideworld_catalog_art_editor_v1(actor,f,'franchise-poster',true,null,upload)->>'kind'<>'invalid' then raise exception 'Missing original accepted'; end if;
 insert into storage.objects(bucket_id,name,metadata) values('sideworld-quest-media','catalog/franchise-poster/'||f::text||'/'||sha||'.webp','{"size":123456}');
 res:=public.sideworld_catalog_art_editor_v1(actor,f,'franchise-poster',true,null,upload);
 if res->>'kind' is distinct from 'saved' then raise exception 'Franchise poster save failed: %',res; end if;
 art:=res->'art';
 if public.sideworld_catalog_art_editor_v1(actor,f,'franchise-poster',true,null,upload)->>'kind' is distinct from 'conflict' then raise exception 'CAS not enforced'; end if;
 if public.sideworld_catalog_art_v1(slug,'franchise-poster') is not null then raise exception 'Unlisted art leaked'; end if;
 fp:=public.sideworld_catalog_preview_v1(actor,a,1,rel,slug,'private-preview','Art fixture')#>>'{candidate,fingerprint}';
 if public.sideworld_catalog_commit_v1(actor,a,1,rel,slug,'private-preview','Art fixture',0,fp)->>'kind' is distinct from 'committed' then raise exception 'Initial listing failed'; end if;
 listing:=public.sideworld_catalog_list_v1(null,100);
 if listing->0->>'franchisePoster' is distinct from '/api/public/catalog/art/franchise-poster/'||slug or listing::text like '%storagePath%' then raise exception 'Franchise poster projection failed: %',listing; end if;
 upload:=jsonb_build_object('sha256',sha,'width',1920,'height',1080,'sizeBytes',123456);
 insert into storage.objects(bucket_id,name,metadata) values('sideworld-quest-media','catalog/quest-landscape/'||a::text||'/'||sha||'.webp','{"size":123456}');
 res:=public.sideworld_catalog_art_editor_v1(actor,a,'quest-landscape',true,null,upload);
 if res->>'kind' is distinct from 'saved' then raise exception 'Landscape save failed: %',res; end if;
 if public.sideworld_catalog_art_v1(slug,'quest-landscape')->>'sourceSha256' is distinct from sha then raise exception 'Landscape resolver failed'; end if;
 if public.sideworld_catalog_commit_v1(actor,a,1,rel,slug,'private-preview','Art fixture',1,fp)->>'kind' is distinct from 'committed' then raise exception 'Republish failed'; end if;
 if public.sideworld_catalog_art_v1(slug,'quest-landscape') is null then raise exception 'Republish lost landscape'; end if;
 if public.sideworld_catalog_commit_v1(actor,a,1,rel,slug,'hidden',null,2,null)->>'kind' is distinct from 'committed' then raise exception 'Hide failed'; end if;
 if public.sideworld_catalog_art_v1(slug,'quest-landscape') is not null or public.sideworld_catalog_art_v1(slug,'franchise-poster') is not null then raise exception 'Hidden listing leaked art'; end if;
 if public.sideworld_catalog_art_editor_v1(actor,f,'franchise-poster',true,art,null)->>'kind' is distinct from 'saved' then raise exception 'Remove failed'; end if;
 if (select engine_content_hash from canon.quest_releases where id=rel) is distinct from repeat('a',64) then raise exception 'Gameplay changed'; end if;
end $art_test$;
rollback;
