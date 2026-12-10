-- REVIEW PROPOSAL ONLY. Not a runnable production migration.
-- Generate migration in OUTLAND after staging and approval. No seed rows.
-- Based on verified live player.can_use_release_v1 signature and semantics.
begin;
create table player.registered_pilot_access (
 release_id uuid primary key references canon.quest_releases(id) on delete restrict,
 engine_content_hash text not null check(engine_content_hash ~ '^[0-9a-f]{64}$'),
 approved_by uuid not null references auth.users(id) on delete restrict,
 approved_at timestamptz not null default now(),
 enabled boolean not null default false,
 expires_at timestamptz not null,
 check(expires_at>approved_at)
);
alter table player.registered_pilot_access enable row level security;
revoke all on table player.registered_pilot_access from public, anon, authenticated, service_role;
-- Operator-managed rows are independent of private/QA access grants.
-- Only reviewed, exact normal private releases may be enabled. No implicit
-- promotion of private_qa, publication, or grant to any unrelated adventure.
create or replace function player.can_use_release_v1(p_actor uuid,p_release uuid)
returns boolean language sql stable security definer set search_path to ''
as $function$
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
      or (
       r.document->>'contractVersion'='1'
       and r.document->>'screenModelVersion'='1'
       and exists(select 1 from player.registered_pilot_access p
        where p.release_id=r.id and p.engine_content_hash=r.engine_content_hash
          and p.enabled and p.expires_at>now())
       and exists(select 1 from auth.users u where u.id=p_actor
        and u.email is not null and u.email_confirmed_at is not null
        and u.is_anonymous is false and u.deleted_at is null
        and (u.banned_until is null or u.banned_until<=now()))
      )
    ))
   )
 ),false);
$function$;
-- Preserve existing postgres-only execution ACL; do not expose this function.
revoke execute on function player.can_use_release_v1(uuid,uuid) from public,anon,authenticated,service_role;
-- Intentionally roll back if this review file is executed directly.
rollback;
