-- REVIEWED STAGING ONLY. Transaction rollback, no production execution.
-- Requires two canonical drafts from different cities, clean metadata and one compatible private release.
begin;
do $$
declare actor uuid; a uuid; b uuid; ar integer; br integer; release uuid;
 sa text; sb text; fp text; fpb text; p jsonb; result jsonb; listed jsonb;
 old_hash text; new_hash text; city_id_a uuid;
begin
 select user_id into actor from shared.user_roles where role::text in ('OWNER','ADMIN') limit 1;
 select d.id,r.id,r.source_revision,d.city_id into a,release,ar,city_id_a
 from canon.quest_drafts d join canon.quest_releases r on r.source_draft_id=d.id
 where d.catalog_metadata='{}'::jsonb and r.visibility='private'
 and r.document->>'screenModelVersion'='1' and r.document->>'contractVersion'='1' limit 1;
 select d.id,d.revision into b,br from canon.quest_drafts d where d.city_id<>city_id_a and d.status='draft'
 and d.catalog_metadata='{}'::jsonb limit 1;
 if actor is null or a is null or b is null then raise exception 'Missing staging fixtures'; end if;
 sa:='qa-a-'||replace(gen_random_uuid()::text,'-','');
 sb:='qa-b-'||replace(gen_random_uuid()::text,'-','');
 select md5(coalesce(string_agg(id::text||engine_content_hash||visibility||document::text,'|' order by id),'')) into old_hash
 from canon.quest_releases where source_draft_id in(a,b);
 p:=public.sideworld_catalog_preview_v1(actor,a,ar,release,sa,'private-preview','QA public summary');
 fp:=p#>>'{candidate,fingerprint}';
 if p->>'kind' is distinct from 'ok' or fp is null then raise exception 'Preview failed'; end if;
 p:=public.sideworld_catalog_preview_v1(actor,b,br,null,sb,'coming-soon','QA public summary');
 fpb:=p#>>'{candidate,fingerprint}';
 if p->>'kind' is distinct from 'ok' or fpb is null then raise exception 'Second preview failed'; end if;
 result:=public.sideworld_catalog_commit_v1(gen_random_uuid(),a,ar,release,sa,'private-preview','QA public summary',0,fp);
 if result->>'kind' is distinct from 'unavailable' then raise exception 'Unauthorized commit accepted'; end if;
 result:=public.sideworld_catalog_commit_v1(actor,a,ar,release,sa,'private-preview','Different copy',0,fp);
 if result->>'kind' is distinct from 'conflict' then raise exception 'Unreviewed change accepted'; end if;
 result:=public.sideworld_catalog_commit_v1(actor,a,ar,release,sa,'private-preview','QA public summary',0,fp);
 if result->>'kind' is distinct from 'committed' then raise exception 'Commit failed'; end if;
 result:=public.sideworld_catalog_commit_v1(actor,b,br,null,sb,'coming-soon','QA public summary',0,fpb);
 if result->>'kind' is distinct from 'committed' then raise exception 'Second city failed'; end if;
 result:=public.sideworld_catalog_commit_v1(actor,a,ar,release,sa,'hidden',null,0,null);
 if result->>'kind' is distinct from 'conflict' then raise exception 'Stale hide accepted'; end if;
 listed:=public.sideworld_catalog_list_v1(null,100);
 if (select count(*) from jsonb_array_elements(listed) j where j->>'slug' in(sa,sb))<>2
 then raise exception 'Both listings not found (requires clean catalog)'; end if;
 if exists(select 1 from jsonb_array_elements(listed) j where j->>'slug' in(sa,sb)
  and j-array['slug','title','premise','status','city','franchise','series','duration','difficulty']<>'{}'::jsonb)
 then raise exception 'Unexpected public fields'; end if;
 -- Simulate changed canonical city name in rollback-only fixture: no stale approval.
 update geo.cities set name='QA changed city' where id=city_id_a;
 if exists(select 1 from jsonb_array_elements(public.sideworld_catalog_list_v1(null,100)) j where j->>'slug'=sa)
 then raise exception 'Changed canonical data silently published'; end if;
 result:=public.sideworld_catalog_commit_v1(actor,a,ar,release,sa,'hidden',null,1,null);
 if result->>'kind' is distinct from 'committed' then raise exception 'Hide failed'; end if;
 if exists(select 1 from jsonb_array_elements(public.sideworld_catalog_list_v1(null,100)) j where j->>'slug'=sa)
 then raise exception 'Hidden entry leaked'; end if;
 select md5(coalesce(string_agg(id::text||engine_content_hash||visibility||document::text,'|' order by id),'')) into new_hash
 from canon.quest_releases where source_draft_id in(a,b);
 if old_hash is distinct from new_hash then raise exception 'Existing release changed'; end if;
 if has_table_privilege('anon','canon.quest_drafts','select')
 or has_table_privilege('authenticated','canon.quest_drafts','select')
 or has_table_privilege('service_role','canon.quest_drafts','update')
 or has_function_privilege('anon','public.sideworld_catalog_list_v1(text,integer)','execute')
 or has_function_privilege('authenticated','public.sideworld_catalog_commit_v1(uuid,uuid,integer,uuid,text,text,text,bigint,text)','execute')
 then raise exception 'Unsafe grants'; end if;
end $$;
rollback;
