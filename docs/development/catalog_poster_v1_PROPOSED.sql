-- Proposed additive RPC; apply only after CI and production authorization.
-- Reuse the immutable quest-media registry and catalog cover selection.
create or replace function public.sideworld_catalog_poster_register_v1(
 p_actor uuid,p_draft uuid,p_revision integer,p_sha256 text,p_width integer,p_height integer,p_confirmed boolean
) returns uuid language plpgsql security definer set search_path='' as $$
declare d canon.quest_drafts; a canon.quest_visual_assets; j uuid; result uuid; path text;
begin
 if not exists(select 1 from shared.user_roles where user_id=p_actor and role::text in ('OWNER','ADMIN'))
 then raise exception 'Admin required'; end if;
 if p_confirmed is distinct from true or p_revision is null or p_revision<1
 or p_sha256 is null or p_sha256 !~ '^[a-f0-9]{64}$'
 or p_width is null or p_height is null or p_width not between 128 and 2730
 or p_height not between 192 and 4096 or p_width*3<>p_height*2
 then raise exception 'Invalid poster or missing public rights confirmation'; end if;
 perform pg_advisory_xact_lock(hashtextextended(p_actor::text,7));
 select * into d from canon.quest_drafts where id=p_draft and status='draft' for update;
 if not found or d.revision<>p_revision or not exists(
 select 1 from canon.quest_draft_revisions where draft_id=p_draft and revision=p_revision)
 then raise exception 'Stale draft revision'; end if;
 path:=p_draft::text||'/r'||p_revision::text||'/'||p_sha256||'.webp';
 if not exists(select 1 from storage.objects where bucket_id='sideworld-quest-media' and name=path)
 then raise exception 'Private object not present'; end if;
 select * into a from canon.quest_visual_assets where storage_path=path;
 if found then
  if a.draft_id=p_draft and a.revision=p_revision and a.source_sha256=p_sha256
   and a.visual_role='cover' and a.approval_status='approved' and a.mime_type='image/webp'
   and a.width=p_width and a.height=p_height then return a.id; end if;
  raise exception 'Storage path already belongs to a different or unapproved asset';
 end if;
 if (select count(*) from canon.quest_visual_jobs where actor_id=p_actor and provider='manual'
 and created_at>now()-interval '24 hours')>=120 then raise exception 'Daily manual media import cap reached'; end if;
 insert into canon.quest_visual_jobs(draft_id,revision,brief_id,actor_id,request_key,provider,model,max_cost_usd)
 values(p_draft,p_revision,'catalog-poster',p_actor,gen_random_uuid(),'manual','catalog-poster-v1',0)
 returning id into j;
 result:=public.sideworld_quest_visual_complete(p_actor,j,p_sha256,'image/webp',p_width,p_height,
 'cover','manual_illustration','Public promotional use explicitly confirmed by authorized Studio editor.',
 '',jsonb_build_object('type','catalog-poster','publicRightsConfirmed',true),0);
 if not public.sideworld_quest_visual_review(p_actor,result,p_sha256,'approved')
 then raise exception 'Poster approval failed'; end if;
 return result;
end $$;
revoke all on function public.sideworld_catalog_poster_register_v1(uuid,uuid,integer,text,integer,integer,boolean) from public,anon,authenticated;
grant execute on function public.sideworld_catalog_poster_register_v1(uuid,uuid,integer,text,integer,integer,boolean) to service_role;

-- Machine gateway reads only safe catalog state. No draft/release document.
create or replace function public.sideworld_catalog_poster_state_v1(p_actor uuid,p_draft uuid)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare d canon.quest_drafts; m jsonb; a canon.quest_visual_assets; c jsonb;
begin
 if not exists(select 1 from shared.user_roles where user_id=p_actor and role::text in ('OWNER','ADMIN'))
 then return jsonb_build_object('kind','unavailable'); end if;
 select * into d from canon.quest_drafts where id=p_draft and status='draft';
 if not found then return jsonb_build_object('kind','unavailable'); end if;
 m:=d.catalog_metadata;
 if coalesce(m->>'visibility','') not in ('coming-soon','private-preview')
 or coalesce(m->>'approvedFingerprint','') !~ '^[a-f0-9]{64}$'
 or coalesce(m->>'generation','') !~ '^[0-9]+$'
 then return jsonb_build_object('kind','unavailable'); end if;
 if m ? 'coverAssetId' then
  select * into a from canon.quest_visual_assets where id=(m->>'coverAssetId')::uuid and draft_id=p_draft
  and visual_role='cover' and approval_status='approved' and mime_type='image/webp';
  if not found then return jsonb_build_object('kind','unavailable'); end if;
  c:=jsonb_build_object('assetId',a.id,'revision',a.revision,'sha256',a.source_sha256,'width',a.width,'height',a.height);
 end if;
 return jsonb_build_object('kind','ready','revision',d.revision,'generation',(m->>'generation')::bigint,
 'catalogFingerprint',m->>'approvedFingerprint','cover',c);
end $$;
revoke all on function public.sideworld_catalog_poster_state_v1(uuid,uuid) from public,anon,authenticated;
grant execute on function public.sideworld_catalog_poster_state_v1(uuid,uuid) to service_role;

-- Compare-and-swap only the selected poster; preserve visibility, copy, slug,
-- release authority, trailer and separately approved artwork.
create or replace function public.sideworld_catalog_poster_publish_v1(
 p_actor uuid,p_draft uuid,p_revision integer,p_sha256 text,p_width integer,p_height integer,
 p_confirmed boolean,p_expected_generation bigint,p_expected_fingerprint text
) returns jsonb language plpgsql security definer set search_path='' as $$
declare d canon.quest_drafts; m jsonb; state jsonb; a uuid; candidate jsonb; result jsonb; source_revision integer; release_id uuid;
begin
 if p_confirmed is distinct from true or not exists(select 1 from shared.user_roles where user_id=p_actor and role::text in ('OWNER','ADMIN'))
 then raise exception 'Admin and rights confirmation required'; end if;
 perform pg_advisory_xact_lock(hashtextextended(p_actor::text,7));
 select * into d from canon.quest_drafts where id=p_draft and status='draft' for update;
 if not found or d.revision is distinct from p_revision then raise exception 'Stale draft'; end if;
 state:=public.sideworld_catalog_poster_state_v1(p_actor,p_draft);
 if state->>'kind' is distinct from 'ready' or (state->>'generation')::bigint is distinct from p_expected_generation
 or state->>'catalogFingerprint' is distinct from p_expected_fingerprint then raise exception 'Stale catalog'; end if;
 m:=d.catalog_metadata;
 a:=public.sideworld_catalog_poster_register_v1(p_actor,p_draft,p_revision,p_sha256,p_width,p_height,p_confirmed);
 if m->>'coverAssetId'=a::text then return public.sideworld_catalog_poster_state_v1(p_actor,p_draft); end if;
 source_revision:=(m->>'sourceRevision')::integer;
 release_id:=(m->>'previewReleaseId')::uuid;
 candidate:=public.sideworld_catalog_preview_v1(p_actor,p_draft,source_revision,release_id,m->>'slug',m->>'visibility',
 m->>'publicTeaser',a,m->'publicTrailer');
 if candidate->>'kind' is distinct from 'ok' then raise exception 'Catalog preview unavailable'; end if;
 result:=public.sideworld_catalog_commit_v1(p_actor,p_draft,source_revision,release_id,m->>'slug',m->>'visibility',
 m->>'publicTeaser',p_expected_generation,candidate#>>'{candidate,fingerprint}',a,m->'publicTrailer');
 if result->>'kind' is distinct from 'committed' then raise exception 'Catalog commit refused'; end if;
 return public.sideworld_catalog_poster_state_v1(p_actor,p_draft);
end $$;
revoke all on function public.sideworld_catalog_poster_publish_v1(uuid,uuid,integer,text,integer,integer,boolean,bigint,text) from public,anon,authenticated;
grant execute on function public.sideworld_catalog_poster_publish_v1(uuid,uuid,integer,text,integer,integer,boolean,bigint,text) to service_role;
