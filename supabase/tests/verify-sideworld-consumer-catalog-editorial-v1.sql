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

do $catalog_test$
declare actor uuid; a uuid; b uuid; ar integer; br integer; release uuid;
 sa text; sb text; fp text; fpb text; p jsonb; result jsonb; listed jsonb;
 old_hash text; new_hash text; city_id_a uuid;
begin
 actor:='cc100000-0000-4000-8000-000000000001';
 a:='cc600000-0000-4000-8000-000000000001';
 b:='cc600000-0000-4000-8000-000000000002';
 release:='cc800000-0000-4000-8000-000000000001';
 ar:=1; br:=1; city_id_a:='cc500000-0000-4000-8000-000000000001';
 sa:='qa-a-'||replace(gen_random_uuid()::text,'-','');
 sb:='qa-b-'||replace(gen_random_uuid()::text,'-','');
 select md5(coalesce(string_agg(id::text||engine_content_hash||visibility||document::text,'|' order by id),'')) into old_hash
 from canon.quest_releases where source_draft_id in(a,b);
 p:=public.sideworld_catalog_preview_v1(actor,a,ar,release,sa,'private-preview','QA public summary');
 fp:=p#>>'{candidate,fingerprint}';
 if p->>'kind' is distinct from 'ok' or fp is null then raise exception 'Private preview failed: %',p; end if;
 p:=public.sideworld_catalog_preview_v1(actor,b,br,null,sb,'coming-soon',null);
 fpb:=p#>>'{candidate,fingerprint}';
 if p->>'kind' is distinct from 'ok' or fpb is null then raise exception 'Second preview failed: %',p; end if;
 if p#>>'{candidate,entry,title}' is distinct from 'Catalog Quest B'
 or p#>>'{candidate,entry,premise}' is distinct from 'Canonical public synopsis B'
 or p#>>'{candidate,entry,duration}' is distinct from '90 min'
 or p#>>'{candidate,entry,difficulty}' is distinct from 'easy'
 then raise exception 'Canonical data not derived'; end if;
 if public.sideworld_catalog_preview_v1(actor,b,br,release,sb,'private-preview',null)->>'kind' is distinct from 'no_preview'
 then raise exception 'Cross-quest private release accepted'; end if;
 if public.sideworld_catalog_preview_v1(actor,b,br,'cc800000-0000-4000-8000-000000000002',sb,'private-preview',null)->>'kind' is distinct from 'no_preview'
 then raise exception 'Private QA release accepted'; end if;
 if jsonb_array_length(public.sideworld_catalog_list_v1(null,100))<>0
 then raise exception 'Unapproved previews leaked'; end if;
 result:=public.sideworld_catalog_commit_v1(gen_random_uuid(),a,ar,release,sa,'private-preview','QA public summary',0,fp);
 if result->>'kind' is distinct from 'unavailable' then raise exception 'Unauthorized commit accepted'; end if;
 result:=public.sideworld_catalog_commit_v1(actor,a,ar,release,sa,'private-preview','Different copy',0,fp);
 if result->>'kind' is distinct from 'conflict' then raise exception 'Unreviewed change accepted'; end if;
 result:=public.sideworld_catalog_commit_v1(actor,a,ar,release,sa,'private-preview','QA public summary',0,fp);
 if result->>'kind' is distinct from 'committed' then raise exception 'Commit failed'; end if;
 result:=public.sideworld_catalog_commit_v1(actor,b,br,null,sb,'coming-soon',null,0,fpb);
 if result->>'kind' is distinct from 'committed' then raise exception 'Second city failed'; end if;
 result:=public.sideworld_catalog_commit_v1(actor,a,ar,release,sa,'hidden',null,0,null);
 if result->>'kind' is distinct from 'conflict' then raise exception 'Stale hide accepted'; end if;
 listed:=public.sideworld_catalog_list_v1(null,100);
 if (select count(*) from jsonb_array_elements(listed) j where j->>'slug' in(sa,sb))<>2
 then raise exception 'Both listings not found (requires clean catalog)'; end if;
 if exists(select 1 from jsonb_array_elements(listed) j where j->>'slug' in(sa,sb)
  and j-array['slug','title','premise','status','city','franchise','series','duration','difficulty']<>'{}'::jsonb)
 then raise exception 'Unexpected public fields'; end if;
 if exists(select 1 from canon.quest_drafts where id in(a,b) and
  catalog_metadata ?| array['title','city','franchise','series','duration','difficulty','synopsis','premise'])
 then raise exception 'Duplicated canonical data stored'; end if;
 if exists(select 1 from canon.quest_drafts where id=b and catalog_metadata ? 'publicTeaser')
 then raise exception 'Unnecessary teaser copy stored'; end if;
 -- Resolve only the exact approved private release using existing entitlement.
 if public.sideworld_catalog_resolve_v1(actor,sa) is distinct from release
 then raise exception 'Authorized owner resolution failed'; end if;
 if public.sideworld_catalog_resolve_v1(null,sa) is not null
 or public.sideworld_catalog_resolve_v1(actor,sb) is not null
 or public.sideworld_catalog_resolve_v1(actor,'missing-slug') is not null
 or public.sideworld_catalog_resolve_v1('cc100000-0000-4000-8000-000000000002',sa) is not null
 then raise exception 'Unavailable or unentitled listing resolved'; end if;
 insert into player.private_access(release_id,actor_id,granted_by)
 values(release,'cc100000-0000-4000-8000-000000000002',actor);
 if public.sideworld_catalog_resolve_v1('cc100000-0000-4000-8000-000000000002',sa) is distinct from release
 then raise exception 'Existing private grant not honored'; end if;
 update player.private_access set revoked_at=now(),revoked_by=actor
 where release_id=release and actor_id='cc100000-0000-4000-8000-000000000002';
 if public.sideworld_catalog_resolve_v1('cc100000-0000-4000-8000-000000000002',sa) is not null
 then raise exception 'Revoked grant still resolved'; end if;
 -- Simulate changed canonical city name in rollback-only fixture: no stale approval.
 update geo.cities set name='QA changed city' where id=city_id_a;
 if exists(select 1 from jsonb_array_elements(public.sideworld_catalog_list_v1(null,100)) j where j->>'slug'=sa)
 then raise exception 'Changed canonical data silently published'; end if;
 if public.sideworld_catalog_resolve_v1(actor,sa) is not null then raise exception 'Stale listing resolved'; end if;
 result:=public.sideworld_catalog_commit_v1(actor,a,ar,release,sa,'hidden',null,1,null);
 if result->>'kind' is distinct from 'committed' then raise exception 'Hide failed'; end if;
 if exists(select 1 from jsonb_array_elements(public.sideworld_catalog_list_v1(null,100)) j where j->>'slug'=sa)
 then raise exception 'Hidden entry leaked'; end if;
 if public.sideworld_catalog_resolve_v1(actor,sa) is not null then raise exception 'Hidden listing resolved'; end if;
 select md5(coalesce(string_agg(id::text||engine_content_hash||visibility||document::text,'|' order by id),'')) into new_hash
 from canon.quest_releases where source_draft_id in(a,b);
 if old_hash is distinct from new_hash then raise exception 'Existing release changed'; end if;
 if has_table_privilege('anon','canon.quest_drafts','select')
 or has_table_privilege('authenticated','canon.quest_drafts','select')
 or has_table_privilege('service_role','canon.quest_drafts','update')
 or has_function_privilege('anon','public.sideworld_catalog_list_v1(text,integer)','execute')
 or has_function_privilege('authenticated','public.sideworld_catalog_commit_v1(uuid,uuid,integer,uuid,text,text,text,bigint,text,uuid,jsonb)','execute')
 or has_function_privilege('anon','public.sideworld_catalog_resolve_v1(uuid,text)','execute')
 or has_function_privilege('authenticated','public.sideworld_catalog_resolve_v1(uuid,text)','execute')
 or not has_function_privilege('service_role','public.sideworld_catalog_resolve_v1(uuid,text)','execute')
 then raise exception 'Unsafe grants'; end if;
 -- Same-draft cover only; private registry approval is insufficient until
 -- the exact cover is part of the explicitly committed public fingerprint.
 insert into canon.quest_visual_assets(id,draft_id,revision,brief_id,asset_version,visual_role,source_kind,
  storage_path,source_sha256,mime_type,width,height,rights_note,approval_status,approved_by,approved_at)
 values ('cc900000-0000-4000-8000-000000000001',a,ar,'cover',1,'cover','manual_illustration',
  a::text||'/r1/'||repeat('a',64)||'.webp',repeat('a',64),'image/webp',512,512,
  'Synthetic cover rights review fixture','approved',actor,now()),
 ('cc900000-0000-4000-8000-000000000002',b,br,'cover',1,'cover','manual_illustration',
  b::text||'/r1/'||repeat('b',64)||'.webp',repeat('b',64),'image/webp',512,512,
  'Synthetic cover rights review fixture','approved',actor,now()),
 ('cc900000-0000-4000-8000-000000000003',b,br,'cover',2,'cover','manual_illustration',
  b::text||'/r1/'||repeat('c',64)||'.webp',repeat('c',64),'image/webp',512,512,
  'Synthetic candidate cover rights fixture','candidate',null,null);
 if public.sideworld_catalog_cover_v1(sb) is not null
 then raise exception 'Internal approval exposed public media'; end if;
 if jsonb_array_length(public.sideworld_catalog_cover_candidates_v1(actor,b))<>1
 or jsonb_array_length(public.sideworld_catalog_cover_candidates_v1(gen_random_uuid(),b))<>0
 then raise exception 'Unsafe cover selection'; end if;
 if public.sideworld_catalog_preview_v1(actor,b,br,null,sb,'coming-soon',null,'cc900000-0000-4000-8000-000000000001')->>'kind' is distinct from 'no_preview'
 or public.sideworld_catalog_preview_v1(actor,b,br,null,sb,'coming-soon',null,'cc900000-0000-4000-8000-000000000003')->>'kind' is distinct from 'no_preview'
 then raise exception 'Cross-draft or candidate cover accepted'; end if;
 p:=public.sideworld_catalog_preview_v1(actor,b,br,null,sb,'coming-soon',null,'cc900000-0000-4000-8000-000000000002');
 fp:=p#>>'{candidate,fingerprint}';
 if fp is null or p#>>'{candidate,entry,image}' is distinct from '/api/public/catalog/cover/'||sb
 then raise exception 'Cover preview invalid'; end if;
 if public.sideworld_catalog_commit_v1(actor,b,br,null,sb,'coming-soon',null,1,fp,null)->>'kind' is distinct from 'conflict'
 then raise exception 'Cover swap accepted'; end if;
 if public.sideworld_catalog_commit_v1(actor,b,br,null,sb,'coming-soon',null,1,fp,'cc900000-0000-4000-8000-000000000002')->>'kind' is distinct from 'committed'
 then raise exception 'Cover approval failed'; end if;
 if public.sideworld_catalog_cover_v1(sb)->>'sourceSha256' is distinct from repeat('b',64)
 then raise exception 'Approved cover descriptor missing'; end if;
 listed:=public.sideworld_catalog_list_v1(null,100);
 if not exists(select 1 from jsonb_array_elements(listed) j where j->>'slug'=sb and j->>'image'='/api/public/catalog/cover/'||sb
 and j-array['slug','title','premise','status','city','franchise','series','duration','difficulty','image']='{}'::jsonb)
 then raise exception 'Public cover projection invalid'; end if;
 update canon.quest_visual_assets set approval_status='retired' where id='cc900000-0000-4000-8000-000000000002';
 if public.sideworld_catalog_cover_v1(sb) is not null or exists(select 1 from jsonb_array_elements(public.sideworld_catalog_list_v1(null,100)) j where j->>'slug'=sb)
 then raise exception 'Retired cover still exposed'; end if;
 if has_function_privilege('anon','public.sideworld_catalog_cover_v1(text)','execute')
 or has_function_privilege('authenticated','public.sideworld_catalog_cover_v1(text)','execute')
 or has_function_privilege('authenticated','public.sideworld_catalog_cover_candidates_v1(uuid,uuid)','execute')
 or not has_function_privilege('service_role','public.sideworld_catalog_cover_v1(text)','execute')
 then raise exception 'Unsafe media grants'; end if;
 raise notice 'PASS: cover approval, scope, retirement, public allowlist and grants';
 -- Separately review public promotional media; no implicit intro publication.
 p:=public.sideworld_catalog_preview_v1(actor,b,br,null,sb,'coming-soon',null,null,
  jsonb_build_object('videoUrl','https://fixture.public.blob.vercel-storage.com/promo-immutable.mp4','sha256',repeat('d',64)));
 fp:=p#>>'{candidate,fingerprint}';
 if fp is null or p#>>'{candidate,entry,trailer}' is distinct from 'https://fixture.public.blob.vercel-storage.com/promo-immutable.mp4'
 then raise exception 'Public trailer preview missing'; end if;
 if public.sideworld_catalog_preview_v1(actor,b,br,null,sb,'coming-soon',null,null,
  jsonb_build_object('videoUrl','https://example.invalid/private.mp4','sha256',repeat('d',64)))->>'kind' is distinct from 'no_preview'
 then raise exception 'Untrusted trailer accepted'; end if;
 if public.sideworld_catalog_commit_v1(actor,b,br,null,sb,'coming-soon',null,2,fp,null,
  jsonb_build_object('videoUrl','https://fixture.public.blob.vercel-storage.com/promo-immutable.mp4','sha256',repeat('e',64)))->>'kind' is distinct from 'conflict'
 then raise exception 'Unreviewed trailer hash accepted'; end if;
 if public.sideworld_catalog_commit_v1(actor,b,br,null,sb,'coming-soon',null,2,fp,null,
  jsonb_build_object('videoUrl','https://fixture.public.blob.vercel-storage.com/promo-immutable.mp4','sha256',repeat('d',64)))->>'kind' is distinct from 'committed'
 then raise exception 'Trailer commit failed'; end if;
 listed:=public.sideworld_catalog_list_v1(null,100);
 if not exists(select 1 from jsonb_array_elements(listed) j where j->>'slug'=sb and j->>'trailer'='https://fixture.public.blob.vercel-storage.com/promo-immutable.mp4'
 and j-array['slug','title','premise','status','city','franchise','series','duration','difficulty','trailer']='{}'::jsonb)
 then raise exception 'Public trailer projection invalid'; end if;
 -- A volatile write and stable read must be separate SQL statements:
 -- otherwise the stable read can see the snapshot before the write.
 result:=public.sideworld_catalog_commit_v1(actor,b,br,null,sb,'hidden',null,3,null);
 if result->>'kind' is distinct from 'committed' then raise exception 'Trailer hide failed: %',result; end if;
 listed:=public.sideworld_catalog_list_v1(null,100);
 if exists(select 1 from jsonb_array_elements(listed) j where j->>'slug'=sb)
 then raise exception 'Hidden trailer listing exposed'; end if;
 raise notice 'PASS: explicit trailer approval, URL allowlist, hash CAS, hidden listing';
 raise notice 'PASS: catalog projection, no duplicates, role/CAS, hidden/stale/cross-quest denial, unchanged releases';
end $catalog_test$;
rollback;
