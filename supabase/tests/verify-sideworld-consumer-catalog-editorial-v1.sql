-- STAGING ONLY, after installing the reviewed proposal. No release edits.
begin;
do $$
declare actor uuid; a uuid; b uuid; sa text; sb text; payload jsonb;
 result jsonb; listed jsonb; before_hash text; after_hash text;
begin
 select user_id into actor from shared.user_roles where role::text in ('OWNER','ADMIN') limit 1;
 select d.id into a from canon.quest_drafts d join canon.quest_releases r on r.source_draft_id=d.id
  where r.visibility in ('private','private_qa') and r.document->>'contractVersion'='1' and r.document->>'screenModelVersion'='1'
  and not exists(select 1 from canon.quest_catalog_entries e where e.draft_id=d.id) limit 1;
 select d.id into b from canon.quest_drafts d join canon.quest_drafts x on x.id=a
  where d.city_id<>x.city_id and not exists(select 1 from canon.quest_catalog_entries e where e.draft_id=d.id) limit 1;
 if actor is null or a is null or b is null then raise exception 'Missing staging fixture prerequisites'; end if;
 sa:='qa-catalog-a-'||replace(gen_random_uuid()::text,'-','');
 sb:='qa-catalog-b-'||replace(gen_random_uuid()::text,'-','');
 payload:='{"title":"QA editorial title","premise":"QA public summary"}'::jsonb;
 select md5(coalesce(string_agg(r.id::text||r.engine_content_hash||r.visibility||r.document::text,'|' order by r.id),'')) into before_hash
 from canon.quest_releases r where r.source_draft_id in (a,b);
 result:=public.sideworld_catalog_commit_v1(null,a,sa,'coming-soon',payload,0);
 if result->>'kind'<>'unavailable' then raise exception 'Missing actor accepted'; end if;
 result:=public.sideworld_catalog_commit_v1(gen_random_uuid(),a,sa,'coming-soon',payload,0);
 if result->>'kind'<>'unavailable' then raise exception 'Unauthorized actor accepted'; end if;
 result:=public.sideworld_catalog_commit_v1(actor,a,sa,'coming-soon',payload||'{"answerKey":"secret"}'::jsonb,0);
 if result->>'kind'<>'invalid' then raise exception 'Unexpected field accepted'; end if;
 result:=public.sideworld_catalog_commit_v1(actor,a,sa,'hidden',payload,0);
 if result->>'kind'<>'committed' then raise exception 'Hidden save failed'; end if;
 if exists(select 1 from jsonb_array_elements(public.sideworld_catalog_list_v1(null,100)) j where j->>'slug'=sa)
 then raise exception 'Hidden listing leaked'; end if;
 result:=public.sideworld_catalog_commit_v1(actor,a,sa,'private-preview',payload,1);
 if result->>'kind'<>'committed' then raise exception 'Compatible preview failed'; end if;
 result:=public.sideworld_catalog_commit_v1(actor,b,sb,'coming-soon',payload,0);
 if result->>'kind'<>'committed' then raise exception 'Second city failed'; end if;
 result:=public.sideworld_catalog_commit_v1(actor,a,sa,'hidden',payload,1);
 if result->>'kind'<>'conflict' then raise exception 'Stale write accepted'; end if;
 result:=public.sideworld_catalog_commit_v1(actor,a,sa||'-renamed','hidden',payload,2);
 if result->>'kind'<>'conflict' then raise exception 'Stable slug changed'; end if;
 listed:=public.sideworld_catalog_list_v1(null,100);
 if (select count(*) from jsonb_array_elements(listed) j where j->>'slug' in(sa,sb))<>2
 then raise exception 'Both approved listings not visible (requires clean staging catalog)'; end if;
 if exists(select 1 from jsonb_array_elements(listed) j where j->>'slug' in(sa,sb) and
  j-array['slug','title','premise','status','city','franchise','series','duration','distance','difficulty']<>'{}'::jsonb)
 then raise exception 'Unexpected public field'; end if;
 if (public.sideworld_catalog_editor_get_v1(null,a))->>'kind'<>'unavailable'
 then raise exception 'Editor authorization failed'; end if;
 result:=public.sideworld_catalog_commit_v1(actor,a,sa,'hidden',payload,2);
 if result->>'kind'<>'committed' then raise exception 'Unpublish failed'; end if;
 if exists(select 1 from jsonb_array_elements(public.sideworld_catalog_list_v1(null,100)) j where j->>'slug'=sa)
 then raise exception 'Unpublished listing leaked'; end if;
 select md5(coalesce(string_agg(r.id::text||r.engine_content_hash||r.visibility||r.document::text,'|' order by r.id),'')) into after_hash
 from canon.quest_releases r where r.source_draft_id in(a,b);
 if before_hash is distinct from after_hash then raise exception 'Canonical releases changed'; end if;
 if has_table_privilege('anon','canon.quest_catalog_entries','select')
  or has_table_privilege('authenticated','canon.quest_catalog_entries','select')
  or has_table_privilege('service_role','canon.quest_catalog_entries','insert')
  or has_function_privilege('anon','public.sideworld_catalog_list_v1(text,integer)','execute')
  or has_function_privilege('authenticated','public.sideworld_catalog_commit_v1(uuid,uuid,text,text,jsonb,bigint)','execute')
 then raise exception 'Unsafe grants'; end if;
end $$;
rollback;
