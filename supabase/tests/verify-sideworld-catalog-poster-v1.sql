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

-- Metadata-only local fixture. Server verifies actual bytes separately.
do $test$
declare actor uuid:='cc100000-0000-4000-8000-000000000001'; player uuid:='cc100000-0000-4000-8000-000000000002';
 d uuid:='cc600000-0000-4000-8000-000000000001'; rel uuid:='cc800000-0000-4000-8000-000000000001';
 sha text:=repeat('d',64); asset uuid; fp text; state jsonb; next_state jsonb; new_sha text:=repeat('e',64); before_doc jsonb; after_doc jsonb; denied boolean;
begin
 if has_function_privilege('anon','public.sideworld_catalog_poster_register_v1(uuid,uuid,integer,text,integer,integer,boolean)','EXECUTE')
 or has_function_privilege('authenticated','public.sideworld_catalog_poster_register_v1(uuid,uuid,integer,text,integer,integer,boolean)','EXECUTE')
 then raise exception 'Client execute grant leaked'; end if;
 select document into before_doc from canon.quest_draft_revisions where draft_id=d and revision=1;
 denied:=false; begin perform public.sideworld_catalog_poster_register_v1(player,d,1,sha,1024,1536,true); exception when others then denied:=true; end;
 if not denied then raise exception 'Non-admin accepted'; end if;
 denied:=false; begin perform public.sideworld_catalog_poster_register_v1(actor,d,1,sha,1024,1536,true); exception when others then denied:=true; end;
 if not denied then raise exception 'Missing storage accepted'; end if;
 insert into storage.objects(bucket_id,name,metadata) values('sideworld-quest-media',d::text||'/r1/'||sha||'.webp','{"size":123456}');
 denied:=false; begin perform public.sideworld_catalog_poster_register_v1(actor,d,1,sha,1024,1536,false); exception when others then denied:=true; end;
 if not denied then raise exception 'Missing public rights accepted'; end if;
 denied:=false; begin perform public.sideworld_catalog_poster_register_v1(actor,d,1,sha,1024,1024,true); exception when others then denied:=true; end;
 if not denied then raise exception 'Wrong aspect accepted'; end if;
 denied:=false; begin perform public.sideworld_catalog_poster_register_v1(actor,d,2,sha,1024,1536,true); exception when others then denied:=true; end;
 if not denied then raise exception 'Stale revision accepted'; end if;
 asset:=public.sideworld_catalog_poster_register_v1(actor,d,1,sha,1024,1536,true);
 if asset is null or asset is distinct from public.sideworld_catalog_poster_register_v1(actor,d,1,sha,1024,1536,true) then raise exception 'Replay failed'; end if;
 if not exists(select 1 from canon.quest_visual_assets where id=asset and visual_role='cover' and approval_status='approved') then raise exception 'Cover not approved'; end if;
 fp:=public.sideworld_catalog_preview_v1(actor,d,1,null,'catalog-poster-fixture','coming-soon','Poster fixture',asset)#>>'{candidate,fingerprint}';
 if public.sideworld_catalog_commit_v1(actor,d,1,null,'catalog-poster-fixture','coming-soon','Poster fixture',0,fp,asset)->>'kind' is distinct from 'committed' then raise exception 'Catalog publication failed'; end if;
 if public.sideworld_catalog_list_v1(null,100)::text not like '%/api/public/catalog/cover/catalog-poster-fixture%' then raise exception 'Poster not projected'; end if;
 state:=public.sideworld_catalog_poster_state_v1(actor,d);
 if state->>'kind' is distinct from 'ready' or state#>>'{cover,assetId}' is distinct from asset::text then raise exception 'Gateway inventory missing'; end if;
 if public.sideworld_catalog_poster_state_v1(player,d)->>'kind' is distinct from 'unavailable' then raise exception 'Gateway unauthorized read'; end if;
 insert into storage.objects(bucket_id,name,metadata) values('sideworld-quest-media',d::text||'/r1/'||new_sha||'.webp','{"size":123456}');
 denied:=false; begin perform public.sideworld_catalog_poster_publish_v1(actor,d,1,new_sha,1024,1536,true,0,state->>'catalogFingerprint'); exception when others then denied:=true; end;
 if not denied then raise exception 'Stale gateway CAS accepted'; end if;
 next_state:=public.sideworld_catalog_poster_publish_v1(actor,d,1,new_sha,1024,1536,true,1,state->>'catalogFingerprint');
 if next_state#>>'{cover,sha256}' is distinct from new_sha or next_state->>'generation' is distinct from '2' then raise exception 'Gateway replacement failed'; end if;
 if (select catalog_metadata->>'publicTeaser' from canon.quest_drafts where id=d) is distinct from 'Poster fixture' or (select catalog_metadata->>'visibility' from canon.quest_drafts where id=d) is distinct from 'coming-soon' then raise exception 'Gateway changed listing copy or visibility'; end if;
 if has_function_privilege('authenticated','public.sideworld_catalog_poster_state_v1(uuid,uuid)','EXECUTE') or has_function_privilege('anon','public.sideworld_catalog_poster_publish_v1(uuid,uuid,integer,text,integer,integer,boolean,bigint,text)','EXECUTE') then raise exception 'Gateway grant leaked'; end if;
 select document into after_doc from canon.quest_draft_revisions where draft_id=d and revision=1;
 if before_doc is distinct from after_doc or (select engine_content_hash from canon.quest_releases where id=rel) is distinct from repeat('a',64) then raise exception 'Gameplay changed'; end if;
end $test$;
rollback;
