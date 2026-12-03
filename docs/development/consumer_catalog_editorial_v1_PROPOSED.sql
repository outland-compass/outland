-- PROPOSAL / DISPOSABLE CI REVIEW ONLY. No new catalog table.
begin;
alter table canon.quest_drafts add column catalog_metadata jsonb not null default '{}'::jsonb
 check(jsonb_typeof(catalog_metadata)='object' and pg_column_size(catalog_metadata)<=4096);
create unique index quest_drafts_catalog_slug_v1 on canon.quest_drafts ((catalog_metadata->>'slug'))
 where catalog_metadata ? 'slug';

-- Private helper: derive only the reviewed fields, never return the document.
-- Pin source revision; preview pins an exact existing private release too.
create function canon.catalog_projection_v1(p_draft uuid,p_revision integer,p_release uuid,
 p_slug text,p_status text,p_teaser text,p_cover uuid default null,p_trailer jsonb default null)
returns jsonb language plpgsql stable set search_path='' as $$
declare d canon.quest_drafts; r canon.quest_releases; doc jsonb;
 city text; franchise text; series text; title text; teaser text; duration text; difficulty text;
 entry jsonb; fingerprint text; cover canon.quest_visual_assets;
begin
 if p_revision is null or p_revision<=0 or p_status is null
  or p_status not in ('coming-soon','private-preview')
  or p_slug is null or length(p_slug)>80 or p_slug !~ '^[a-z0-9]+(-[a-z0-9]+)*$'
  or p_slug ~ '^[a-f0-9]{8}(-[a-f0-9]{4}){3}-[a-f0-9]{12}$'
  or (p_status='coming-soon' and p_release is not null)
  or (p_status='private-preview' and p_release is null)
 then return null; end if;
 select * into d from canon.quest_drafts where id=p_draft and status='draft';
 if not found then return null; end if;
 if p_status='private-preview' then
  select * into r from canon.quest_releases where id=p_release and source_draft_id=d.id
   and source_revision=p_revision and visibility='private'
   and document->>'contractVersion'='1' and document->>'screenModelVersion'='1';
  if not found then return null; end if;
  doc:=r.document;
 else
  select v.document into doc from canon.quest_draft_revisions v
   where v.draft_id=d.id and v.revision=p_revision;
  if not found then return null; end if;
 end if;
 select c.name,f.name,s.name into city,franchise,series
 from geo.cities c cross join canon.franchises f cross join canon.series s
 where c.id=d.city_id and f.id=d.franchise_id and s.id=d.series_id and s.franchise_id=f.id;
 if not found then return null; end if;
 title:=btrim(doc->>'title');
 teaser:=btrim(coalesce(p_teaser,doc->>'synopsis'));
 duration:=d.input_snapshot#>>'{brief,durationMinutes}';
 difficulty:=btrim(d.input_snapshot#>>'{brief,difficulty}');
 -- Public copy must be deliberately reviewed, not simply considered safe because it is short.
 if title is null or length(title) not between 1 and 120 or teaser is null
  or length(teaser) not between 1 and 500 or city is null or length(city) not between 1 and 100
  or franchise is null or length(franchise) not between 1 and 100
  or series is null or length(series) not between 1 and 100
  or concat_ws(' ',title,teaser,city,franchise,series) ~ '[[:cntrl:]<>]'
  or concat_ws(' ',title,teaser,city,franchise,series) ~* '[a-f0-9]{8}(-[a-f0-9]{4}){3}-[a-f0-9]{12}'
 then return null; end if;
 if duration is not null and duration ~ '^[1-9][0-9]{0,2}$' then duration:=duration||' min'; else duration:=null; end if;
 if difficulty is null or difficulty not in ('easy','moderate','hard') then difficulty:=null; end if;
 entry:=jsonb_strip_nulls(jsonb_build_object('slug',p_slug,'status',p_status,'title',title,
  'city',city,'franchise',franchise,'series',series,'premise',teaser,'duration',duration,'difficulty',difficulty));
 if p_cover is not null then
  select * into cover from canon.quest_visual_assets
   where id=p_cover and draft_id=p_draft and visual_role='cover' and approval_status='approved';
  if not found then return null; end if;
  entry:=entry||jsonb_build_object('image','/api/public/catalog/cover/'||p_slug);
 end if;
 -- Public promotional video is optional, independently selected and reviewed.
 -- Store only the immutable public object reference and verified digest; never
 -- derive this from gameplay intro metadata without an explicit selection.
 if p_trailer is not null then
  if jsonb_typeof(p_trailer) is distinct from 'object' then return null; end if;
  if not (p_trailer ?& array['videoUrl','sha256'])
   or (p_trailer-array['videoUrl','sha256'])<>'{}'::jsonb
   or jsonb_typeof(p_trailer->'videoUrl') is distinct from 'string'
   or jsonb_typeof(p_trailer->'sha256') is distinct from 'string'
   or length(p_trailer->>'videoUrl')>2048
   or coalesce(p_trailer->>'videoUrl','') !~ '^https://[a-z0-9]+[.]public[.]blob[.]vercel-storage[.]com/[A-Za-z0-9_./%~-]+[.](mp4|webm)$'
   or coalesce(p_trailer->>'sha256','') !~ '^[a-f0-9]{64}$'
  then return null; end if;
  entry:=entry||jsonb_build_object('trailer',p_trailer->>'videoUrl');
 end if;
 fingerprint:=encode(sha256(convert_to(jsonb_build_object('entry',entry,'revision',p_revision,
   'draft',p_draft,'release',p_release,'engineHash',r.engine_content_hash,'trailer',p_trailer,'cover',case when p_cover is not null then jsonb_build_object('id',cover.id,'revision',cover.revision,'hash',cover.source_sha256,'bucket',cover.storage_bucket,'path',cover.storage_path,'mime',cover.mime_type,'rights',cover.rights_note,'approvedBy',cover.approved_by,'approvedAt',cover.approved_at) else null end)::text,'UTF8')),'hex');
 return jsonb_build_object('entry',entry,'fingerprint',fingerprint);
end $$;
revoke all on function canon.catalog_projection_v1(uuid,integer,uuid,text,text,text,uuid,jsonb) from public,anon,authenticated,service_role;

-- Trusted Studio backend must authenticate the actor independently; role guard
-- follows the existing service-only Studio RPC contract. Preview is read-only.
create function public.sideworld_catalog_preview_v1(p_actor uuid,p_draft uuid,p_revision integer,
 p_release uuid,p_slug text,p_status text,p_teaser text,p_cover uuid default null,p_trailer jsonb default null)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare saved jsonb; candidate jsonb;
begin
 if p_actor is null or not exists(select 1 from shared.user_roles where user_id=p_actor and role::text in ('OWNER','ADMIN'))
 then return jsonb_build_object('kind','unavailable'); end if;
 select catalog_metadata into saved from canon.quest_drafts where id=p_draft;
 if not found then return jsonb_build_object('kind','unavailable'); end if;
 candidate:=canon.catalog_projection_v1(p_draft,p_revision,p_release,p_slug,p_status,p_teaser,p_cover,p_trailer);
 return jsonb_build_object('kind',case when candidate is null then 'no_preview' else 'ok' end,
  'generation',coalesce((saved->>'generation')::bigint,0),'saved',saved,'candidate',candidate);
end $$;
revoke all on function public.sideworld_catalog_preview_v1(uuid,uuid,integer,uuid,text,text,text,uuid,jsonb) from public,anon,authenticated;
grant execute on function public.sideworld_catalog_preview_v1(uuid,uuid,integer,uuid,text,text,text,uuid,jsonb) to service_role;

-- Explicit approval of exactly the derived preview. Only metadata changes.
create function public.sideworld_catalog_commit_v1(p_actor uuid,p_draft uuid,p_revision integer,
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
revoke all on function public.sideworld_catalog_list_v1(text,integer) from public,anon,authenticated;
grant execute on function public.sideworld_catalog_list_v1(text,integer) to service_role;
-- Only a trusted server with a verified actor can resolve a public slug.
-- Reuse the exact approved projection and existing release entitlement.
-- This is not a grant, a new publication pointer, or a public ID mapping.
create function public.sideworld_catalog_resolve_v1(p_actor uuid,p_slug text)
returns uuid language sql stable security definer set search_path='' as $catalog_resolve$
 select r.id
 from canon.quest_drafts d
 join canon.quest_releases r on r.id=(d.catalog_metadata->>'previewReleaseId')::uuid
   and r.source_draft_id=d.id and r.visibility='private'
 where p_actor is not null and length(p_slug) between 1 and 80
   and p_slug ~ '^[a-z0-9]+(-[a-z0-9]+)*$'
   and d.catalog_metadata->>'slug'=p_slug
   and d.catalog_metadata->>'visibility'='private-preview'
   and d.catalog_metadata->>'approvedAt' is not null
   and d.catalog_metadata->>'approvedBy' is not null
   and canon.catalog_projection_v1(d.id,(d.catalog_metadata->>'sourceRevision')::integer,
     r.id,p_slug,'private-preview',d.catalog_metadata->>'publicTeaser',(d.catalog_metadata->>'coverAssetId')::uuid,d.catalog_metadata->'publicTrailer')->>'fingerprint'
       =d.catalog_metadata->>'approvedFingerprint'
   and player.can_use_release_v1(p_actor,r.id)
$catalog_resolve$;
revoke all on function public.sideworld_catalog_resolve_v1(uuid,text) from public,anon,authenticated;
grant execute on function public.sideworld_catalog_resolve_v1(uuid,text) to service_role;
-- Admin-only selection list. No private Storage path is exposed to the UI.
create function public.sideworld_catalog_cover_candidates_v1(p_actor uuid,p_draft uuid)
returns jsonb language sql stable security definer set search_path='' as $$
 select coalesce(jsonb_agg(jsonb_build_object('id',a.id,'revision',a.revision,
  'briefId',a.brief_id,'assetVersion',a.asset_version,'rightsNote',a.rights_note)
  order by a.revision desc,a.asset_version desc,a.id),'[]'::jsonb)
 from canon.quest_visual_assets a
 where a.draft_id=p_draft and a.visual_role='cover' and a.approval_status='approved'
 and exists(select 1 from shared.user_roles where user_id=p_actor and role::text in ('OWNER','ADMIN'))
$$;
revoke all on function public.sideworld_catalog_cover_candidates_v1(uuid,uuid) from public,anon,authenticated;
grant execute on function public.sideworld_catalog_cover_candidates_v1(uuid,uuid) to service_role;

-- Dedicated trusted-server lookup. The caller must verify bytes before serving
-- them and must never serialize this internal descriptor to a public client.
create function public.sideworld_catalog_cover_v1(p_slug text)
returns jsonb language sql stable security definer set search_path='' as $$
 select jsonb_build_object('storageBucket',a.storage_bucket,'storagePath',a.storage_path,
   'sourceSha256',a.source_sha256,'mimeType',a.mime_type)
 from canon.quest_drafts d
 join canon.quest_visual_assets a on a.id=(d.catalog_metadata->>'coverAssetId')::uuid
  and a.draft_id=d.id and a.visual_role='cover' and a.approval_status='approved'
 where length(p_slug) between 1 and 80 and p_slug ~ '^[a-z0-9]+(-[a-z0-9]+)*$'
  and d.catalog_metadata->>'slug'=p_slug
  and d.catalog_metadata->>'visibility' in ('coming-soon','private-preview')
  and d.catalog_metadata->>'approvedAt' is not null and d.catalog_metadata->>'approvedBy' is not null
  and canon.catalog_projection_v1(d.id,(d.catalog_metadata->>'sourceRevision')::integer,
    (d.catalog_metadata->>'previewReleaseId')::uuid,p_slug,d.catalog_metadata->>'visibility',
    d.catalog_metadata->>'publicTeaser',a.id,d.catalog_metadata->'publicTrailer')->>'fingerprint'=d.catalog_metadata->>'approvedFingerprint'
$$;
revoke all on function public.sideworld_catalog_cover_v1(text) from public,anon,authenticated;
grant execute on function public.sideworld_catalog_cover_v1(text) to service_role;
commit;
