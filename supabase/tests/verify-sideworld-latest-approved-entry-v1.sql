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

do $test$
declare actor uuid:='cc100000-0000-4000-8000-000000000001';
 d uuid:='cc600000-0000-4000-8000-000000000001';
 r uuid:='cc800000-0000-4000-8000-000000000001';
 r2 uuid:='cc800000-0000-4000-8000-000000000003';
 stranger uuid:='cc100000-0000-4000-8000-000000000002';
 slug text:='latest-approved-fixture';
 p jsonb; meta jsonb; after_meta jsonb; doc jsonb; res jsonb;
begin
 select document into doc from canon.quest_releases where id=r;
 p:=public.sideworld_catalog_preview_v1(actor,d,1,r,slug,'private-preview','Reviewed public copy');
 if public.sideworld_catalog_commit_v1(actor,d,1,r,slug,'private-preview','Reviewed public copy',0,p#>>'{candidate,fingerprint}')->>'kind'<>'committed'
 then raise exception 'Initial approval failed'; end if;
 select catalog_metadata into meta from canon.quest_drafts where id=d;
 res:=public.sideworld_private_release_editor_save_v1(actor,r,repeat('a',64),doc||jsonb_build_object('privateCopy','corrected'),repeat('c',64));
 if res->>'kind'<>'saved' then raise exception 'Private edit failed: %',res; end if;
 select catalog_metadata into after_meta from canon.quest_drafts where id=d;
 if (after_meta-array['approvedFingerprint','generation']) is distinct from (meta-array['approvedFingerprint','generation'])
 or after_meta->>'generation'<>'2'
 or public.sideworld_catalog_resolve_v1(actor,slug) is distinct from r
 then raise exception 'Safe private edit invalidated listing or changed public metadata'; end if;
 if public.sideworld_player_latest_approved_release_v1(stranger,r) is not null
 or public.sideworld_player_latest_approved_release_v1(null,r) is not null
 then raise exception 'Unauthorized resolution'; end if;
 -- Newer release for the same canonical quest, not a different city.
 update canon.quest_drafts set revision=2 where id=d;
 insert into canon.quest_draft_revisions(draft_id,revision,document,diagnostics,edited_by)
 values(d,2,doc,'[]',actor);
 -- Simulate historical coexistence only in this rollback-only disposable test.
 -- Current production guard rightly forbids creating a second canonical authority.
 -- Never weaken the production guard or use this setup outside isolated fixtures.
 alter table canon.quest_releases disable trigger sideworld_release_v1_guard;
 insert into canon.quest_releases(id,source_draft_id,source_revision,document,engine_content_hash,visibility,created_by)
 values(r2,d,2,doc,repeat('d',64),'private',actor);
 alter table canon.quest_releases enable trigger sideworld_release_v1_guard;
 if public.sideworld_player_latest_approved_release_v1(actor,r) is distinct from r
 then raise exception 'Unapproved newer release selected'; end if;
 p:=public.sideworld_catalog_preview_v1(actor,d,2,r2,slug,'private-preview','Reviewed public copy');
 if public.sideworld_catalog_commit_v1(actor,d,2,r2,slug,'private-preview','Reviewed public copy',2,p#>>'{candidate,fingerprint}')->>'kind'<>'committed'
 then raise exception 'New approval failed'; end if;
 if public.sideworld_player_latest_approved_release_v1(actor,r) is distinct from r2
 then raise exception 'Stale default release'; end if;
 if not exists(select 1 from jsonb_array_elements(public.sideworld_player_library_list_v1(actor)) x where x->>'latestApprovedVersionId'=r2::text)
 then raise exception 'Library missing approved release'; end if;
 res:=public.sideworld_private_release_editor_save_v1(actor,r2,repeat('d',64),doc||jsonb_build_object('title','Unreviewed public title'),repeat('e',64));
 if res->>'kind'<>'saved' or public.sideworld_catalog_resolve_v1(actor,slug) is not null
 or public.sideworld_player_latest_approved_release_v1(actor,r) is not null
 then raise exception 'Changed public copy was silently approved'; end if;
 -- Subsequent private-only edit must not resurrect an already-invalid public approval.
 select document into doc from canon.quest_releases where id=r2;
 res:=public.sideworld_private_release_editor_save_v1(actor,r2,repeat('e',64),doc||jsonb_build_object('privateCopy','another correction'),repeat('f',64));
 if res->>'kind'<>'saved' or public.sideworld_catalog_resolve_v1(actor,slug) is not null
 then raise exception 'Stale approval resurrected'; end if;
 raise notice 'PASS latest approved resolver, private carry-forward, public invalidation and authorization';
end $test$;
rollback;
