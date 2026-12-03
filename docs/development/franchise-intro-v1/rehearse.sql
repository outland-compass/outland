\set ON_ERROR_STOP on
\ir fixture.sql
insert into shared.user_roles values ('00000000-0000-4000-8000-000000000001','OWNER'),('00000000-0000-4000-8000-000000000002','ADMIN');
insert into canon.franchises values
 ('10000000-0000-4000-8000-000000000001','20000000-0000-4000-8000-000000000001','{"unrelated":{"keep":true}}'),
 ('10000000-0000-4000-8000-000000000002','20000000-0000-4000-8000-000000000002','{"unrelated":{"keep":true}}');
insert into canon.quest_drafts values
 ('30000000-0000-4000-8000-000000000001','20000000-0000-4000-8000-000000000001','10000000-0000-4000-8000-000000000001'),
 ('30000000-0000-4000-8000-000000000002','20000000-0000-4000-8000-000000000002','10000000-0000-4000-8000-000000000002');
insert into canon.quest_releases(id,source_draft_id,source_revision,visibility,engine_content_hash,document) values
 ('40000000-0000-4000-8000-000000000001','30000000-0000-4000-8000-000000000001',17,'private','hash-one','{"scope":{"franchiseId":"10000000-0000-4000-8000-000000000001","universeId":"20000000-0000-4000-8000-000000000001"},"answerKey":{"synthetic":"unchanged"}}'),
 ('40000000-0000-4000-8000-000000000002','30000000-0000-4000-8000-000000000002',3,'private','hash-two','{"scope":{"franchiseId":"10000000-0000-4000-8000-000000000002","universeId":"20000000-0000-4000-8000-000000000002"}}'),
 ('40000000-0000-4000-8000-000000000003','30000000-0000-4000-8000-000000000001',4,'private','hash-three','{"scope":{"franchiseId":"10000000-0000-4000-8000-000000000002","universeId":"20000000-0000-4000-8000-000000000001"}}');
create temporary table baseline as select * from canon.quest_releases;
\ir projection.review.sql
\ir studio-guard.review.sql
do $$
declare actor uuid:='00000000-0000-4000-8000-000000000001';
 stranger uuid:='00000000-0000-4000-8000-000000000099';
 f1 uuid:='10000000-0000-4000-8000-000000000001'; f2 uuid:='10000000-0000-4000-8000-000000000002';
 u1 uuid:='20000000-0000-4000-8000-000000000001'; u2 uuid:='20000000-0000-4000-8000-000000000002';
 r1 uuid:='40000000-0000-4000-8000-000000000001'; r2 uuid:='40000000-0000-4000-8000-000000000002';
 r3 uuid:='40000000-0000-4000-8000-000000000003';
 v1 jsonb:=jsonb_build_object('status','approved','title','Synthetic A','version',2,'videoUrl','https://synthetica.public.blob.vercel-storage.com/intro.mp4','sha256',repeat('a',64));
 v2 jsonb:=jsonb_build_object('status','approved','title','Synthetic B','version',1,'videoUrl','https://syntheticb.public.blob.vercel-storage.com/intro.webm','sha256',repeat('b',64));
 fn text;
begin
 foreach fn in array array['public.sideworld_studio_franchise_intro_get_v1(uuid,uuid,uuid)','public.sideworld_studio_franchise_intro_save_v1(uuid,uuid,uuid,jsonb,jsonb)','public.sideworld_player_release_get_v1(uuid,uuid)'] loop
  if has_function_privilege('anon',fn,'EXECUTE') or has_function_privilege('authenticated',fn,'EXECUTE') or not has_function_privilege('service_role',fn,'EXECUTE') then raise exception 'ACL failed: %',fn; end if;
 end loop;
 if public.sideworld_player_release_get_v1(stranger,r1) is not null then raise exception 'unauthorized release'; end if;
 if public.sideworld_player_release_get_v1(actor,r1) ? 'franchiseIntro' then raise exception 'intro without approval'; end if;
 if (public.sideworld_studio_franchise_intro_get_v1(actor,u1,f1)->'intro') is distinct from 'null'::jsonb then raise exception 'initial read'; end if;
 if public.sideworld_studio_franchise_intro_save_v1(stranger,u1,f1,null,v1)->>'kind' is distinct from 'forbidden' then raise exception 'admin guard'; end if;
 if public.sideworld_studio_franchise_intro_save_v1(actor,u2,f1,null,v1)->>'kind' is distinct from 'unavailable' then raise exception 'scope guard'; end if;
 if public.sideworld_studio_franchise_intro_save_v1(actor,u1,f1,null,v1||'{"status":"candidate"}')->>'kind' is distinct from 'invalid' then raise exception 'candidate accepted'; end if;
 if public.sideworld_studio_franchise_intro_save_v1(actor,u1,f1,null,v1||'{"private":"secret"}')->>'kind' is distinct from 'invalid' then raise exception 'unexpected fields accepted'; end if;
 if public.sideworld_studio_franchise_intro_save_v1(actor,u1,f1,null,v1||'{"videoUrl":"https://localhost/intro.mp4"}')->>'kind' is distinct from 'invalid' then raise exception 'unsafe host accepted'; end if;
 if public.sideworld_studio_franchise_intro_save_v1(actor,u1,f1,null,v1)->>'kind' is distinct from 'saved' then raise exception 'valid save failed'; end if;
 if public.sideworld_studio_franchise_intro_save_v1(actor,u1,f1,null,v2)->>'kind' is distinct from 'conflict' then raise exception 'CAS failed'; end if;
 if public.sideworld_studio_franchise_intro_save_v1(actor,u2,f2,null,v2)->>'kind' is distinct from 'saved' then raise exception 'second franchise save failed'; end if;
 if public.sideworld_player_release_get_v1(actor,r1)->'franchiseIntro' is distinct from v1 or public.sideworld_player_release_get_v1(actor,r2)->'franchiseIntro' is distinct from v2 then raise exception 'franchise isolation'; end if;
 if public.sideworld_player_release_get_v1(actor,r3) ? 'franchiseIntro' then raise exception 'mismatched release scope'; end if;
 if public.sideworld_player_release_get_v1(stranger,r1) is not null then raise exception 'unauthorized projection'; end if;
 if public.sideworld_studio_franchise_intro_save_v1(actor,u1,f1,v1,null)->>'kind' is distinct from 'saved' then raise exception 'disable failed'; end if;
 if public.sideworld_player_release_get_v1(actor,r1) ? 'franchiseIntro' then raise exception 'disable projection'; end if;
 if (select metadata from canon.franchises where id=f1) is distinct from '{"unrelated":{"keep":true}}'::jsonb then raise exception 'unrelated metadata changed'; end if;
 if exists((select * from baseline except select * from canon.quest_releases) union all (select * from canon.quest_releases except select * from baseline)) then raise exception 'release mutation'; end if;
end $$;
\ir rollback.review.sql
do $$
begin
 if public.sideworld_player_release_get_v1('00000000-0000-4000-8000-000000000001','40000000-0000-4000-8000-000000000002') ? 'franchiseIntro' then raise exception 'rollback projection remains'; end if;
 if has_function_privilege('authenticated','public.sideworld_player_release_get_v1(uuid,uuid)','EXECUTE') then raise exception 'rollback ACL'; end if;
end $$;
select 'PASS: authorization, franchise isolation, CAS, disable, release parity, rollback' result;
