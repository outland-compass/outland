-- Rehearsal against a disposable restore of the verified production snapshot (2026-12-03). Expects /tmp/reh/{migration,rollback}.sql. Runs in one transaction and ROLLBACKs.
\set ON_ERROR_STOP on
begin;
create temp table base_rel as select * from canon.quest_releases;
create temp table base_fr as select id,metadata from canon.franchises;
create temp table base_fn as select md5(pg_get_functiondef(p.oid)) d, p.proacl::text acl from pg_proc p where p.oid='public.sideworld_player_release_get_v1(uuid,uuid)'::regprocedure;
select 'baseline fn md5', d, acl from base_fn;
\i /tmp/reh/migration.sql
-- synthetic Dubai/Rome releases (rolled back at the end) copying the R17 document shape, same franchise, no city/release hardcoding
select set_config('app.fid','3755dd3c-0c10-423e-9fe5-2ddde365fbed',false);
do $$
declare owner_id uuid; stranger uuid:='00000000-0000-4000-8000-000000000099';
 r17 uuid:='467183b4-89e6-4954-881b-c939651c8eed'; fid uuid:='3755dd3c-0c10-423e-9fe5-2ddde365fbed';
 uid uuid; v jsonb; rel jsonb; got jsonb; before_doc text; chron uuid:='bddbe27b-3db5-4114-9117-4771d7645de0';
 uni_bta uuid; uni_ch uuid; uni_other uuid; r_dubai uuid:=gen_random_uuid(); r_rome uuid:=gen_random_uuid(); d_rome uuid:=gen_random_uuid();
 d_dubai uuid:='ee5c7c24-42de-4e85-b941-1ab35fca718f'; fn text; cnt int;
begin
 select user_id into owner_id from shared.user_roles where role::text='OWNER' limit 1;
 select universe_id into uni_bta from canon.franchises where id=fid;
 select universe_id into uni_ch from canon.franchises where id=chron; select universe_id into uni_other from canon.franchises where id='c250081c-6e0b-4aa4-9ad9-5dd4143f30d5';
 v:=jsonb_build_object('status','approved','title','Beyond the Atlas','version',2,
  'videoUrl','https://545qqent4zss4ar8.public.blob.vercel-storage.com/BEYOND_THE_ATLAS_V2_30s_1080x1920_24fps.mp4',
  'sha256','d5eedb42b21633aeb053e18cccab0ae7cdc5bc455aace8130e9ba8c4a6fe034e');
 -- ACLs
 foreach fn in array array['public.sideworld_studio_franchise_intro_get_v1(uuid,uuid,uuid)','public.sideworld_studio_franchise_intro_save_v1(uuid,uuid,uuid,jsonb,jsonb)','public.sideworld_player_release_get_v1(uuid,uuid)'] loop
  if has_function_privilege('anon',fn,'EXECUTE') or has_function_privilege('authenticated',fn,'EXECUTE') or has_function_privilege('public',fn,'EXECUTE') or not has_function_privilege('service_role',fn,'EXECUTE') then raise exception 'ACL %',fn; end if;
 end loop;
 -- before activation: no intro, and document identical to baseline
 got:=public.sideworld_player_release_get_v1(owner_id,r17);
 if got ? 'franchiseIntro' then raise exception 'intro before activation'; end if;
 if got->>'contentHash' is distinct from 'dabfd8eeb783c46378a27ec3bb5f78932303b8fa8237d0ceabcdf74b0b651a1d' or got->>'revision'<>'17' or got->>'visibility'<>'private' then raise exception 'R17 envelope'; end if;
 if public.sideworld_player_release_get_v1(stranger,r17) is not null then raise exception 'stranger sees release'; end if;
 -- Studio authz + scope
 if public.sideworld_studio_franchise_intro_save_v1(stranger,uni_bta,fid,null,v)->>'kind'<>'forbidden' then raise exception 'save by stranger'; end if;
 if public.sideworld_studio_franchise_intro_get_v1(stranger,uni_bta,fid)->>'kind'<>'forbidden' then raise exception 'get by stranger'; end if;
 if public.sideworld_studio_franchise_intro_save_v1(owner_id,uni_other,fid,null,v)->>'kind'<>'unavailable' then raise exception 'wrong universe'; end if;
 -- invalid inputs
 if public.sideworld_studio_franchise_intro_save_v1(owner_id,uni_bta,fid,null,v||'{"status":"candidate"}')->>'kind'<>'invalid' then raise exception 'candidate'; end if;
 if public.sideworld_studio_franchise_intro_save_v1(owner_id,uni_bta,fid,null,v||'{"sha256":"abc"}')->>'kind'<>'invalid' then raise exception 'bad sha'; end if;
 if public.sideworld_studio_franchise_intro_save_v1(owner_id,uni_bta,fid,null,v||'{"videoUrl":"https://evil.example/x.mp4"}')->>'kind'<>'invalid' then raise exception 'bad host'; end if;
 -- CAS: wrong expected
 if public.sideworld_studio_franchise_intro_save_v1(owner_id,uni_bta,fid,v,v)->>'kind'<>'conflict' then raise exception 'cas expected non-null on empty'; end if;
 -- activation
 if public.sideworld_studio_franchise_intro_save_v1(owner_id,uni_bta,fid,null,v)->>'kind'<>'saved' then raise exception 'activate'; end if;
 if public.sideworld_studio_franchise_intro_save_v1(owner_id,uni_bta,fid,null,v)->>'kind'<>'conflict' then raise exception 'cas replay'; end if;
 if (select metadata->'source_version' from canon.franchises where id=fid) is null then raise exception 'other metadata lost'; end if;
 got:=public.sideworld_player_release_get_v1(owner_id,r17);
 if got->'franchiseIntro' is distinct from v then raise exception 'R17 intro projection'; end if;
 if public.sideworld_player_release_get_v1(stranger,r17) is not null then raise exception 'stranger after activation'; end if;
 -- all Novi Sad releases resolve identical intro; releases of other franchise would not
 for uid in select id from canon.quest_releases where visibility='private' and source_draft_id in ('d53c11cf-e5ea-4f36-a1b8-5301a20dfb1e','3b90e5a7-588f-44be-b5dc-fb2387b093c9') loop
   if public.sideworld_player_release_get_v1(owner_id,uid)->'franchiseIntro' is distinct from v then raise exception 'novi sad release % intro',uid; end if;
 end loop;
 -- synthetic Dubai and Rome releases, same franchise
 set local session_replication_role=replica;
 insert into canon.quest_releases select (jsonb_populate_record(r,jsonb_build_object('id',r_dubai,'source_draft_id',d_dubai,'source_revision',1))).* from canon.quest_releases r where id=r17;
 insert into canon.quest_drafts select (jsonb_populate_record(d,jsonb_build_object('id',d_rome,'city_id','7446a61b-03ae-4d82-88ce-95d7757a3760','request_key',gen_random_uuid()))).* from canon.quest_drafts d where id=d_dubai;
 insert into canon.quest_releases select (jsonb_populate_record(r,jsonb_build_object('id',r_rome,'source_draft_id',d_rome,'source_revision',1))).* from canon.quest_releases r where id=r17;
 set local session_replication_role=origin;
 if public.sideworld_player_release_get_v1(owner_id,r_dubai)->'franchiseIntro' is distinct from v then raise exception 'dubai intro'; end if;
 if public.sideworld_player_release_get_v1(owner_id,r_rome)->'franchiseIntro' is distinct from v then raise exception 'rome intro'; end if;
 -- franchise isolation: other franchise intro does not leak to BTA releases and vice-versa
 if public.sideworld_studio_franchise_intro_save_v1(owner_id,uni_ch,chron,null,v||'{"title":"Other","version":9}')->>'kind'<>'saved' then raise exception 'chronicles save'; end if;
 if public.sideworld_player_release_get_v1(owner_id,r17)->'franchiseIntro' is distinct from v then raise exception 'isolation leak'; end if;
 if (select metadata->'franchiseIntro'->>'title' from canon.franchises where id=fid)<>'Beyond the Atlas' then raise exception 'cross write'; end if;
 -- deactivation with CAS
 if public.sideworld_studio_franchise_intro_save_v1(owner_id,uni_bta,fid,null,null)->>'kind'<>'conflict' then raise exception 'deactivate stale'; end if;
 if public.sideworld_studio_franchise_intro_save_v1(owner_id,uni_bta,fid,v,null)->>'kind'<>'saved' then raise exception 'deactivate'; end if;
 if public.sideworld_player_release_get_v1(owner_id,r17) ? 'franchiseIntro' then raise exception 'projection after deactivate'; end if;
 -- re-activate then rollback of function
 if public.sideworld_studio_franchise_intro_save_v1(owner_id,uni_bta,fid,null,v)->>'kind'<>'saved' then raise exception 'reactivate'; end if;
 -- release rows unchanged (excluding synthetic additions)
 select count(*) into cnt from ((select * from base_rel except select * from canon.quest_releases)) x; if cnt<>0 then raise exception 'release mutated'; end if;
 raise notice 'ALL REAL-DATA CHECKS PASS (authz, isolation, CAS, activate, deactivate, Novi Sad/Dubai/Rome)';
end $$;
-- rollback definition
\i /tmp/reh/rollback.sql
do $$ declare o uuid; begin select user_id into o from shared.user_roles where role::text='OWNER' limit 1;
 if public.sideworld_player_release_get_v1(o,'467183b4-89e6-4954-881b-c939651c8eed') ? 'franchiseIntro' then raise exception 'rollback projection remains'; end if;
 if (select d from base_fn) is distinct from md5(pg_get_functiondef('public.sideworld_player_release_get_v1(uuid,uuid)'::regprocedure)) then raise exception 'rollback def != baseline'; end if;
 if (select acl from base_fn) is distinct from (select proacl::text from pg_proc where oid='public.sideworld_player_release_get_v1(uuid,uuid)'::regprocedure) then raise exception 'rollback acl'; end if;
 raise notice 'ROLLBACK RESTORES EXACT BASELINE DEFINITION AND ACL'; end $$;
rollback;
