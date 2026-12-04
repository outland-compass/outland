-- Catalog artwork extension: no new tables, columns, buckets or gameplay edits.
-- Apply only after review, local fixture, backup/restore readiness and owner authorization.
begin;
create function canon.catalog_art_descriptor_v1(p_owner uuid,p_role text,p_media jsonb)
returns jsonb language sql stable set search_path='' as $$
 select jsonb_build_object('storageBucket','sideworld-quest-media','storagePath',p_media->>'storagePath',
   'sourceSha256',p_media->>'sha256','mimeType','image/webp')
 where p_role in ('franchise-poster','franchise-landscape','quest-landscape')
   and p_media->>'status'='approved' and p_media->>'approvedBy' is not null
   and p_media->>'approvedAt' is not null
   and p_media->>'sha256' ~ '^[a-f0-9]{64}$'
   and p_media->>'storagePath'='catalog/'||p_role||'/'||p_owner::text||'/'||(p_media->>'sha256')||'.webp'
   and p_media->>'sizeBytes' ~ '^[1-9][0-9]{1,6}$'
   and exists(select 1 from storage.objects o where o.bucket_id='sideworld-quest-media'
    and o.name=p_media->>'storagePath' and o.metadata->>'size'=p_media->>'sizeBytes')
$$;
revoke all on function canon.catalog_art_descriptor_v1(uuid,text,jsonb) from public,anon,authenticated;
create function canon.catalog_art_for_draft_v1(p_draft uuid,p_role text)
returns jsonb language sql stable set search_path='' as $$
 select case when p_role='quest-landscape' then
  canon.catalog_art_descriptor_v1(d.id,p_role,d.catalog_metadata#>array['catalogArtwork',p_role])
 else canon.catalog_art_descriptor_v1(f.id,p_role,f.metadata#>array['catalogArtwork',p_role]) end
 from canon.quest_drafts d join canon.franchises f on f.id=d.franchise_id and f.universe_id=d.universe_id
 where d.id=p_draft and (p_role='quest-landscape' or f.status='active')
$$;
revoke all on function canon.catalog_art_for_draft_v1(uuid,text) from public,anon,authenticated;

-- One guarded editor for three optional slots. The Studio server verifies actual
-- WebP bytes and rights before calling write; the database enforces scope, CAS,
-- safe namespace, immutable object existence and the owner/admin boundary.
create function public.sideworld_catalog_art_editor_v1(p_actor uuid,p_owner uuid,p_role text,p_write boolean,
 p_expected jsonb default null,p_upload jsonb default null)
returns jsonb language plpgsql security definer set search_path='' as $$
declare m jsonb; current_art jsonb; art_map jsonb; next_art jsonb; h text; path text; w integer; ht integer; sz integer;
begin
 if p_actor is null or not exists(select 1 from shared.user_roles where user_id=p_actor and role::text in ('OWNER','ADMIN'))
 then return jsonb_build_object('kind','forbidden'); end if;
 if p_role is null or p_role not in ('franchise-poster','franchise-landscape','quest-landscape') or p_write is null
 then return jsonb_build_object('kind','invalid'); end if;
 if p_role='quest-landscape' then
  select catalog_metadata into m from canon.quest_drafts where id=p_owner and status='draft' for update;
 else
  select metadata into m from canon.franchises where id=p_owner and status<>'archived' for update;
 end if;
 if not found then return jsonb_build_object('kind','unavailable'); end if;
 m:=coalesce(m,'{}'::jsonb);
 art_map:=coalesce(m->'catalogArtwork','{}'::jsonb);
 if jsonb_typeof(m)<>'object' or jsonb_typeof(art_map)<>'object' then return jsonb_build_object('kind','invalid'); end if;
 current_art:=coalesce(art_map->p_role,'null'::jsonb);
 if not p_write then return jsonb_build_object('kind','ready','art',current_art); end if;
 if current_art is distinct from coalesce(p_expected,'null'::jsonb) then return jsonb_build_object('kind','conflict'); end if;
 if p_upload is null or p_upload='null'::jsonb then
  next_art:='null'::jsonb; art_map:=art_map-p_role;
 else
  if jsonb_typeof(p_upload) is distinct from 'object'
    or not (p_upload ?& array['sha256','width','height','sizeBytes'])
    or (p_upload-array['sha256','width','height','sizeBytes'])<>'{}'::jsonb
    or coalesce(p_upload->>'sha256','') !~ '^[a-f0-9]{64}$'
    or coalesce(p_upload->>'width','') !~ '^[1-9][0-9]{2,3}$'
    or coalesce(p_upload->>'height','') !~ '^[1-9][0-9]{2,3}$'
    or coalesce(p_upload->>'sizeBytes','') !~ '^[1-9][0-9]{1,6}$'
   then return jsonb_build_object('kind','invalid'); end if;
  h:=p_upload->>'sha256'; w:=(p_upload->>'width')::integer; ht:=(p_upload->>'height')::integer; sz:=(p_upload->>'sizeBytes')::integer;
  if w<512 or ht<512 or greatest(w,ht)>1920 or sz<30 or sz>2097152
   or (p_role='franchise-poster' and abs(w*3-ht*2)>ht/20)
   or (p_role<>'franchise-poster' and abs(w*9-ht*16)>ht/3)
  then return jsonb_build_object('kind','invalid'); end if;
  path:='catalog/'||p_role||'/'||p_owner::text||'/'||h||'.webp';
  next_art:=p_upload||jsonb_build_object('status','approved','storagePath',path,'version',
    coalesce((current_art->>'version')::integer,0)+1,'approvedBy',p_actor,'approvedAt',now(),
    'rightsNote','Public promotional use explicitly confirmed by authorized Studio editor.');
  if canon.catalog_art_descriptor_v1(p_owner,p_role,next_art) is null then return jsonb_build_object('kind','invalid'); end if;
  art_map:=art_map||jsonb_build_object(p_role,next_art);
 end if;
 m:=m||jsonb_build_object('catalogArtwork',art_map);
 if p_role='quest-landscape' then
  if pg_column_size(m)>4096 then return jsonb_build_object('kind','invalid'); end if;
  update canon.quest_drafts set catalog_metadata=m where id=p_owner;
 else
  update canon.franchises set metadata=m where id=p_owner;
 end if;
 return jsonb_build_object('kind','saved','art',next_art);
end $$;
revoke all on function public.sideworld_catalog_art_editor_v1(uuid,uuid,text,boolean,jsonb,jsonb) from public,anon,authenticated;
grant execute on function public.sideworld_catalog_art_editor_v1(uuid,uuid,text,boolean,jsonb,jsonb) to service_role;

-- Existing catalog fingerprint still validates listing and release identity.
-- Artwork is independently reviewed. No raw metadata or internal IDs leave this resolver.
create function public.sideworld_catalog_art_v1(p_slug text,p_role text)
returns jsonb language sql stable security definer set search_path='' as $$
 select canon.catalog_art_for_draft_v1(d.id,p_role)
 from canon.quest_drafts d
 where p_role in ('franchise-poster','franchise-landscape','quest-landscape')
  and length(p_slug) between 1 and 80 and p_slug ~ '^[a-z0-9]+(-[a-z0-9]+)*$'
  and d.catalog_metadata->>'slug'=p_slug
  and d.catalog_metadata->>'visibility' in ('coming-soon','private-preview')
  and d.catalog_metadata->>'approvedAt' is not null and d.catalog_metadata->>'approvedBy' is not null
  and canon.catalog_projection_v1(d.id,(d.catalog_metadata->>'sourceRevision')::integer,
   (d.catalog_metadata->>'previewReleaseId')::uuid,p_slug,d.catalog_metadata->>'visibility',
   d.catalog_metadata->>'publicTeaser',(d.catalog_metadata->>'coverAssetId')::uuid,d.catalog_metadata->'publicTrailer')->>'fingerprint'=d.catalog_metadata->>'approvedFingerprint'
$$;
revoke all on function public.sideworld_catalog_art_v1(text,text) from public,anon,authenticated;
grant execute on function public.sideworld_catalog_art_v1(text,text) to service_role;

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
  -- Independently reviewed marketing assets survive listing edits/hide.
  if jsonb_typeof(saved->'catalogArtwork')='object' then
   next_meta:=next_meta||jsonb_build_object('catalogArtwork',saved->'catalogArtwork');
  end if;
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
  select d.catalog_metadata->>'slug' slug,(p.value->'entry')||jsonb_strip_nulls(jsonb_build_object(
   'landscape',case when canon.catalog_art_for_draft_v1(d.id,'quest-landscape') is not null then '/api/public/catalog/art/quest-landscape/'||(d.catalog_metadata->>'slug') end,
   'franchisePoster',case when canon.catalog_art_for_draft_v1(d.id,'franchise-poster') is not null then '/api/public/catalog/art/franchise-poster/'||(d.catalog_metadata->>'slug') end,
   'franchiseLandscape',case when canon.catalog_art_for_draft_v1(d.id,'franchise-landscape') is not null then '/api/public/catalog/art/franchise-landscape/'||(d.catalog_metadata->>'slug') end)) entry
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

commit;
