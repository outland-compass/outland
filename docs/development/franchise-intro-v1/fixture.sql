-- Isolated synthetic fixture only. Do not run on any real database.
create role anon nologin;
create role authenticated nologin;
create role service_role nologin;
create schema canon;
create schema shared;
create schema player;
create table shared.user_roles(user_id uuid not null,role text not null);
create table canon.franchises(id uuid primary key,universe_id uuid not null,metadata jsonb);
create table canon.quest_drafts(id uuid primary key,universe_id uuid not null,franchise_id uuid not null references canon.franchises(id));
create table canon.quest_releases(id uuid primary key,source_draft_id uuid not null references canon.quest_drafts(id),source_revision integer,visibility text,engine_content_hash text,document jsonb,editorial_approved_at timestamptz,field_verified_at timestamptz,media_cleared_at timestamptz,published_at timestamptz);
create table player.qa_access(release_id uuid,actor_id uuid,expires_at timestamptz,revoked_at timestamptz);
create table player.private_access(release_id uuid,actor_id uuid,revoked_at timestamptz);
-- Production definitions copied verbatim on 2026-12-03, only fixture tables above.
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
$function$;
CREATE OR REPLACE FUNCTION public.sideworld_player_release_get_v1(p_actor uuid, p_release_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare r canon.quest_releases;
begin
  if p_actor is null or not player.can_use_release_v1(p_actor,p_release_id) then return null; end if;
  select * into r from canon.quest_releases where id=p_release_id;
  if not found then return null; end if;
  return jsonb_build_object('versionId',r.id,'questId',r.source_draft_id,
    'revision',r.source_revision,'visibility',r.visibility,
    'contentHash',r.engine_content_hash,'document',r.document);
end $function$;
revoke all on function public.sideworld_player_release_get_v1(uuid,uuid) from public,anon,authenticated;
grant execute on function public.sideworld_player_release_get_v1(uuid,uuid) to service_role;
