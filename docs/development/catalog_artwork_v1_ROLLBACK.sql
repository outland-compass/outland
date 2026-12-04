-- Revert only new RPC surface; do not delete originals or metadata.
begin;
create or replace function public.sideworld_catalog_commit_v1(p_actor uuid,p_draft uuid,p_revision integer,
 p_release uuid,p_slug text,p_status text,p_teaser text,p_expected_generation bigint,p_expected_fingerprint text,p_cover uuid default null,p_trailer jsonb default null)
returns jsonb language plpgsql security definer set search_path='' as $$
declare saved jsonb; candidate jsonb; next_meta jsonb; generation bigint;
begin
 if p_actor is null or not exists(select 1 from shared.user_roles where user_id=p_actor and role::text in ('OWNER','ADMIN'))
 then return jsonb_build_object('kind','unavailable'); end if;
 if p_expected_generation is null or p_expected_generation<0 or p_expected_generation>=9223372036854775807
  or p_status is null or p_status not in ('hidden','coming-soon','private-preview')
  or (p_teaser is not null and (length(p_teaser)>500 or length(btrim(p_teaser))=0))
 then return jsonb_build_object('kind','invalid'); end if;
 select catalog_metadata into saved from canon.quest_drafts where id=p_draft for update;
 if not found then return jsonb_build_object('kind','unavailable'); end if;
 generation:=coalesce((saved->>'generation')::bigint,0);
 if generation<>p_expected_generation then return jsonb_build_object('kind','conflict'); end if;
 if p_status='hidden' then
  next_meta:=jsonb_strip_nulls(jsonb_build_object('visibility','hidden','slug',saved->>'slug','generation',generation+1));
 else
  if saved ? 'slug' and saved->>'slug' is distinct from p_slug then return jsonb_build_object('kind','conflict'); end if;
  candidate:=canon.catalog_projection_v1(p_draft,p_revision,p_release,p_slug,p_status,p_teaser,p_cover,p_trailer);
  if candidate is null then return jsonb_build_object('kind','invalid'); end if;
  if p_expected_fingerprint is null or candidate->>'fingerprint' is distinct from p_expected_fingerprint
  then return jsonb_build_object('kind','conflict'); end if;
  next_meta:=jsonb_strip_nulls(jsonb_build_object('visibility',p_status,'slug',p_slug,'sourceRevision',p_revision,
   'previewReleaseId',p_release,'coverAssetId',p_cover,'publicTrailer',p_trailer,'publicTeaser',btrim(p_teaser),'approvedFingerprint',p_expected_fingerprint,
   'generation',generation+1,'approvedBy',p_actor,'approvedAt',now()));
 end if;
 begin
  update canon.quest_drafts set catalog_metadata=next_meta where id=p_draft;
 exception when unique_violation then return jsonb_build_object('kind','conflict');
 end;
 return jsonb_build_object('kind','committed','generation',generation+1,'status',p_status);
end $$;
revoke all on function public.sideworld_catalog_commit_v1(uuid,uuid,integer,uuid,text,text,text,bigint,text,uuid,jsonb) from public,anon,authenticated;
grant execute on function public.sideworld_catalog_commit_v1(uuid,uuid,integer,uuid,text,text,text,bigint,text,uuid,jsonb) to service_role;

-- Catalog is a read-only projection, not a stored copy. No private IDs/hashes
-- or raw metadata cross this boundary. Stale content disappears until reviewed.
create function public.sideworld_catalog_list_v1(p_after_slug text default null,p_limit integer default 100)
returns jsonb language sql stable security definer set search_path='' as $$
 select coalesce(jsonb_agg(entry order by slug),'[]'::jsonb) from (
  select d.catalog_metadata->>'slug' slug,p.value->'entry' entry
  from canon.quest_drafts d
  cross join lateral (select canon.catalog_projection_v1(d.id,(d.catalog_metadata->>'sourceRevision')::integer,
   (d.catalog_metadata->>'previewReleaseId')::uuid,d.catalog_metadata->>'slug',d.catalog_metadata->>'visibility',
   d.catalog_metadata->>'publicTeaser',(d.catalog_metadata->>'coverAssetId')::uuid,d.catalog_metadata->'publicTrailer') value) p
  where d.catalog_metadata->>'visibility' in ('coming-soon','private-preview')
   and d.catalog_metadata->>'approvedAt' is not null and d.catalog_metadata->>'approvedBy' is not null
   and p.value->>'fingerprint'=d.catalog_metadata->>'approvedFingerprint'
   and (p_after_slug is null or d.catalog_metadata->>'slug'>p_after_slug)
  order by d.catalog_metadata->>'slug' limit greatest(1,least(coalesce(p_limit,100),100))
 ) q
$$;
create or replace function public.sideworld_catalog_list_v1(p_after_slug text default null,p_limit integer default 100)
returns jsonb language sql stable security definer set search_path='' as $$
 select coalesce(jsonb_agg(entry order by slug),'[]'::jsonb) from (
  select d.catalog_metadata->>'slug' slug,p.value->'entry' entry
  from canon.quest_drafts d
  cross join lateral (select canon.catalog_projection_v1(d.id,(d.catalog_metadata->>'sourceRevision')::integer,
   (d.catalog_metadata->>'previewReleaseId')::uuid,d.catalog_metadata->>'slug',d.catalog_metadata->>'visibility',
   d.catalog_metadata->>'publicTeaser',(d.catalog_metadata->>'coverAssetId')::uuid,d.catalog_metadata->'publicTrailer') value) p
  where d.catalog_metadata->>'visibility' in ('coming-soon','private-preview')
   and d.catalog_metadata->>'approvedAt' is not null and d.catalog_metadata->>'approvedBy' is not null
   and p.value->>'fingerprint'=d.catalog_metadata->>'approvedFingerprint'
   and (p_after_slug is null or d.catalog_metadata->>'slug'>p_after_slug)
  order by d.catalog_metadata->>'slug' limit greatest(1,least(coalesce(p_limit,100),100))
 ) q
$$;
drop function public.sideworld_catalog_art_v1(text,text);
drop function public.sideworld_catalog_art_editor_v1(uuid,uuid,text,boolean,jsonb,jsonb);
drop function canon.catalog_art_for_draft_v1(uuid,text);
drop function canon.catalog_art_descriptor_v1(uuid,text,jsonb);
commit;
