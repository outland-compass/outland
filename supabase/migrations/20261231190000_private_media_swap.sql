-- Exact media substitutions on existing private releases only. The existing editor
-- remains the single writer for release CAS and approved catalog projection.
create function public.sideworld_private_media_swap_v1(
 p_actor uuid, p_release uuid, p_expected_hash text, p_new_hash text,
 p_changes jsonb, p_restore boolean
) returns jsonb language plpgsql security definer set search_path='' as $$
declare
 r record; a record; meta jsonb; result jsonb; d jsonb; m jsonb; c jsonb;
 path text[]; seen text[] := '{}'; slot text; active_preview boolean;
begin
 if p_restore is null or jsonb_typeof(p_changes) is distinct from 'array'
    or jsonb_array_length(p_changes) not between 1 and 12
    or not exists(select from shared.user_roles where user_id=p_actor and role::text in ('OWNER','ADMIN'))
 then raise exception 'Invalid media operation'; end if;
 select * into strict r from canon.quest_releases where id=p_release
   and engine_content_hash=p_expected_hash and visibility in ('private','private_qa') for update;
 select catalog_metadata into strict meta from canon.quest_drafts
   where id=r.source_draft_id and revision=r.source_revision for update;
 active_preview:=meta->>'visibility'='private-preview' and meta->>'previewReleaseId'=p_release::text;
 d:=r.document;
 for c in select value from jsonb_array_elements(p_changes) loop
   if not (c ?& array['scene','screen','media','asset','old','brief','sha','revision'])
      or not (coalesce(c->>'scene','') ~ '^[0-9]+$' and coalesce(c->>'screen','') ~ '^[0-9]+$'
      and coalesce(c->>'media','') ~ '^[0-9]+$') then raise exception 'Invalid path'; end if;
   path:=array['scenes',(c->>'scene')::int::text,'screens',(c->>'screen')::int::text,'media',(c->>'media')::int::text];
   slot:=array_to_string(path,'/');
   m:=d#>path;
   if slot=any(seen) or m is null or m->>'assetId' is distinct from c->>'old'
      or m->>'assetId'=c->>'asset' or jsonb_array_length(m->'editorialReferences')<>1
      or m#>>'{editorialReferences,0,assetId}' is distinct from m->>'assetId'
      or m#>>'{editorialReferences,0,briefId}' is distinct from c->>'brief'
      or not coalesce(((d#>path[1:4])->>'kind'='story' and m->>'role'='primary' and m->>'presentation'='single')
        or ((d#>path[1:4])#>>'{puzzle,interaction}'='ordering' and m->>'role'='detail'
         and m->>'presentation'='gallery' and m ? 'optionId'),false)
   then raise exception 'Media target changed'; end if;
   seen:=array_append(seen,slot);
   -- The displaced original must remain usable for the inverse operation.
   perform 1 from canon.quest_visual_assets v join storage.objects o
      on o.bucket_id=v.storage_bucket and o.name=v.storage_path
     where v.id=(m->>'assetId')::uuid and v.approval_status='approved'
       and v.source_sha256=m->>'sourceSha256' and v.draft_id=r.source_draft_id
       and v.brief_id=c->>'brief' and v.revision=(m->>'sourceRevision')::int for share of v;
   if not found then raise exception 'Missing rollback original'; end if;
   select v.* into strict a from canon.quest_visual_assets v join storage.objects o
     on o.bucket_id=v.storage_bucket and o.name=v.storage_path
     where v.id=(c->>'asset')::uuid and v.source_sha256=c->>'sha' and v.brief_id=c->>'brief'
       and v.draft_id=r.source_draft_id and v.revision=(c->>'revision')::int
       and v.revision between 1 and r.source_revision and (p_restore or v.revision=r.source_revision)
       and v.mime_type='image/webp' and nullif(btrim(v.rights_note),'') is not null
       and (case when m ? 'optionId' then v.visual_role='puzzle_evidence'
                 else v.visual_role in ('sketchbook','atlas','scene_backdrop') end)
     for update of v;
   if a.approval_status='candidate' and not p_restore then
     if public.sideworld_quest_visual_review(p_actor,a.id,a.source_sha256,'approved') is not true
       then raise exception 'Approval refused'; end if;
   elsif a.approval_status is distinct from 'approved' then raise exception 'Unavailable asset'; end if;
   m:=jsonb_set(m,'{editorialReferences,0,assetId}',to_jsonb(a.id))||
     jsonb_build_object('assetId',a.id,'sourceSha256',a.source_sha256,'sourceRevision',a.revision);
   d:=jsonb_set(d,path,m,false);
 end loop;
 result:=public.sideworld_private_release_editor_save_v1(p_actor,p_release,p_expected_hash,d,p_new_hash);
 if result->>'kind' is distinct from 'saved' or result->>'contentHash' is distinct from p_new_hash
 then raise exception 'Release save refused'; end if;
 if active_preview then
   select catalog_metadata into strict meta from canon.quest_drafts where id=r.source_draft_id;
   if meta->>'approvedFingerprint' is null or meta->>'approvedFingerprint' is distinct from
     (canon.catalog_projection_v1(r.source_draft_id,r.source_revision,r.id,meta->>'slug','private-preview',
       meta->>'publicTeaser',(meta->>'coverAssetId')::uuid,meta->'publicTrailer')->>'fingerprint')
   then raise exception 'Catalog approval would be lost'; end if;
 end if;
 -- Leave previously stale sessions and unrelated releases untouched.
 update player.quest_runs set engine_content_hash=p_new_hash
   where release_id=p_release and engine_content_hash=p_expected_hash;
 update canon.quest_prologue_films set engine_hash=p_new_hash
   where release_id=p_release and engine_hash=p_expected_hash;
 return result;
end $$;
revoke all on function public.sideworld_private_media_swap_v1(uuid,uuid,text,text,jsonb,boolean) from public,anon,authenticated;
grant execute on function public.sideworld_private_media_swap_v1(uuid,uuid,text,text,jsonb,boolean) to service_role;
