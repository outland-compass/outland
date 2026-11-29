-- STAGING ONLY after installing proposed SQL. Everything rolls back.
-- Requires one existing canonical Scene Screens draft and an OWNER/ADMIN.
-- Synthetic hashes are DB fixtures, not valid Player engine hashes.
begin;
do $$
declare
 src canon.quest_drafts;
 doc jsonb;
 actor uuid;
 draft uuid;
 first_id uuid;
 second_id uuid;
 result jsonb;
 h1 text:=repeat('a',64);
 h2 text:=repeat('b',64);
 h3 text:=repeat('c',64);
begin
 select user_id into actor from shared.user_roles where role::text in ('OWNER','ADMIN') limit 1;
 select source_draft_id,document into draft,doc from canon.quest_releases
 where document->>'screenModelVersion'='1' limit 1;
 select * into src from canon.quest_drafts where id=draft;
 if actor is null or src.id is null then raise exception 'Missing staging fixture prerequisites'; end if;
 insert into canon.quest_drafts(universe_id,franchise_id,series_id,city_id,created_by,request_key,input_snapshot,status,revision)
 values(src.universe_id,src.franchise_id,src.series_id,src.city_id,actor,gen_random_uuid(),src.input_snapshot,'draft',1)
 returning id into draft;
 insert into canon.quest_draft_revisions(draft_id,revision,document,diagnostics,edited_by)
 values(draft,1,doc,'[]'::jsonb,actor);
 insert into canon.quest_releases(source_draft_id,source_revision,document,engine_content_hash,visibility,created_by)
 values(draft,1,doc,h1,'private',actor) returning id into first_id;
 result:=public.sideworld_living_quest_promote_v1(actor,draft,first_id,h1,0);
 if result->>'kind' is distinct from 'approval_required' then raise exception 'Missing approvals not denied: %',result; end if;
 if public.sideworld_living_quest_resolve_v1(first_id) is not null then raise exception 'Private release exposed'; end if;
 result:=public.sideworld_living_quest_promote_v1(gen_random_uuid(),draft,first_id,h1,0);
 if result->>'kind' is distinct from 'unavailable' then raise exception 'Unauthorized actor accepted'; end if;
 update canon.quest_releases set editorial_approved_at=now(),field_verified_at=now(),media_cleared_at=now() where id=first_id;
 -- Change private content; approval must be invalidated even if new hash supplied.
 update canon.quest_releases set document=jsonb_set(doc,'{title}',to_jsonb('Test updated title'::text)),engine_content_hash=h3 where id=first_id;
 result:=public.sideworld_living_quest_promote_v1(actor,draft,first_id,h3,0);
 if result->>'kind' is distinct from 'approval_required' then raise exception 'Stale approvals accepted'; end if;
 update canon.quest_releases set editorial_approved_at=now(),field_verified_at=now(),media_cleared_at=now() where id=first_id;
 result:=public.sideworld_living_quest_promote_v1(actor,draft,first_id,h1,0);
 if result->>'kind' is distinct from 'conflict' then raise exception 'Stale candidate hash accepted'; end if;
 result:=public.sideworld_living_quest_promote_v1(actor,draft,first_id,h3,0);
 if result->>'kind' is distinct from 'promoted' or result->>'entryReleaseId' is distinct from first_id::text then raise exception 'First publication failed: %',result; end if;
 -- Fork exact current snapshot as the existing lifecycle contract expects.
 select document into doc from canon.quest_releases where id=first_id;
 insert into canon.quest_draft_revisions(draft_id,revision,document,diagnostics,edited_by)
 values(draft,2,doc,'[]'::jsonb,actor);
 update canon.quest_drafts set revision=2 where id=draft;
 insert into canon.quest_releases(source_draft_id,source_revision,document,engine_content_hash,visibility,created_by,
 editorial_approved_at,field_verified_at,media_cleared_at)
 values(draft,2,doc,h2,'private',actor,now(),now(),now()) returning id into second_id;
 result:=public.sideworld_living_quest_promote_v1(actor,draft,second_id,h2,0);
 if result->>'kind' is distinct from 'conflict' then raise exception 'Stale pointer generation accepted'; end if;
 result:=public.sideworld_living_quest_promote_v1(actor,draft,second_id,h2,1);
 if result->>'kind' is distinct from 'promoted' or result->>'entryReleaseId' is distinct from first_id::text then raise exception 'Successor promotion failed: %',result; end if;
 if public.sideworld_living_quest_resolve_v1(first_id)->>'releaseId' is distinct from second_id::text then raise exception 'Stable link did not follow successor'; end if;
 if not exists(select 1 from canon.quest_releases where id=first_id and visibility='published' and engine_content_hash=h3) then raise exception 'Previous snapshot changed'; end if;
 result:=public.sideworld_living_quest_promote_v1(actor,draft,first_id,h3,2);
 if result->>'kind' is distinct from 'promoted' or result->>'generation' is distinct from '3' then raise exception 'Rollback failed: %',result; end if;
 if public.sideworld_living_quest_resolve_v1(first_id)->>'releaseId' is distinct from first_id::text then raise exception 'Stable link rollback failed'; end if;
 if (select count(*) from canon.quest_publication_events where draft_id=draft)<>3 then raise exception 'Publication history incomplete'; end if;
 if has_function_privilege('anon','public.sideworld_living_quest_promote_v1(uuid,uuid,uuid,text,bigint)','execute') or
    has_function_privilege('authenticated','public.sideworld_living_quest_promote_v1(uuid,uuid,uuid,text,bigint)','execute') then raise exception 'Unsafe RPC grants'; end if;
end $$;
rollback;
