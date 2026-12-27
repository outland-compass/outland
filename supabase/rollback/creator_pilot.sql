begin;
update player.creator_program set enabled=false;
do $restore$
begin
 if to_regprocedure('public.sideworld_catalog_resolve_v1(uuid,text)') is not null then
CREATE OR REPLACE FUNCTION public.sideworld_catalog_resolve_v1(p_actor uuid, p_slug text)
 RETURNS uuid
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
$function$
;
end if; end $restore$;
CREATE OR REPLACE FUNCTION player.can_use_release_v1(p_actor uuid, p_release uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
 select coalesce(p_actor is not null and exists(
   select 1 from canon.quest_releases r where r.id=p_release and (
    (r.visibility='published' and r.editorial_approved_at is not null
      and r.field_verified_at is not null and r.media_cleared_at is not null
      and r.published_at is not null)
    or (r.visibility='private_qa' and exists(
      select 1 from player.qa_access g where g.release_id=r.id
       and g.actor_id=p_actor and g.expires_at>now() and g.revoked_at is null))
    or (r.visibility='private' and (
      exists(select 1 from shared.user_roles u where u.user_id=p_actor
       and u.role::text in ('OWNER','ADMIN'))
      or exists(select 1 from player.private_access a where a.release_id=r.id
       and a.actor_id=p_actor and a.revoked_at is null)
    ))
   )
 ),false);
$function$
;
commit;
