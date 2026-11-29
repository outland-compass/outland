-- Living Quest V1: additive publication pointer; review/staging only.
-- Never rewrite a published snapshot or relax existing publication gates.
begin;
create table canon.quest_publications (
 draft_id uuid primary key references canon.quest_drafts(id) on delete restrict,
 entry_release_id uuid not null unique references canon.quest_releases(id) on delete restrict,
 current_release_id uuid not null references canon.quest_releases(id) on delete restrict,
 generation bigint not null check(generation>0),
 updated_at timestamptz not null default now()
);
create table canon.quest_publication_events (
 draft_id uuid not null references canon.quest_publications(draft_id) on delete restrict,
 generation bigint not null check(generation>0),
 previous_release_id uuid references canon.quest_releases(id) on delete restrict,
 release_id uuid not null references canon.quest_releases(id) on delete restrict,
 content_hash text not null check(content_hash ~ '^[0-9a-f]{64}$'),
 actor_id uuid not null references auth.users(id) on delete restrict,
 created_at timestamptz not null default now(),
 primary key(draft_id,generation)
);
alter table canon.quest_publications enable row level security;
alter table canon.quest_publication_events enable row level security;
revoke all on canon.quest_publications,canon.quest_publication_events from public,anon,authenticated,service_role;

-- Approvals describe exact content, not just the release identity. An
-- in-place edit of any unpublished candidate invalidates all its approvals.
-- The existing immutability/identity/hash guard remains authoritative.
create function canon.clear_living_quest_approvals_v1()
returns trigger language plpgsql set search_path='' as $
begin
 if new.document is distinct from old.document or
    new.engine_content_hash is distinct from old.engine_content_hash then
   new.editorial_approved_at:=null;
   new.field_verified_at:=null;
   new.media_cleared_at:=null;
   new.published_at:=null;
 end if;
 return new;
end $;
revoke all on function canon.clear_living_quest_approvals_v1() from public,anon,authenticated,service_role;
create trigger clear_living_quest_approvals_v1
before update of document,engine_content_hash on canon.quest_releases
for each row execute function canon.clear_living_quest_approvals_v1();

-- Stable entry ID is the first published release's ID. Only public metadata;
-- not an entitlement, document fetch, asset grant or a run rebinding.
create function public.sideworld_living_quest_resolve_v1(p_entry uuid)
returns jsonb language sql stable security definer set search_path='' as $$
 select jsonb_build_object('entryReleaseId',q.entry_release_id,'releaseId',r.id,
   'draftId',q.draft_id,'revision',r.source_revision,'generation',q.generation)
 from canon.quest_publications q
 join canon.quest_releases r on r.id=q.current_release_id and r.source_draft_id=q.draft_id
 where q.entry_release_id=p_entry and r.visibility='published'
   and r.editorial_approved_at is not null and r.field_verified_at is not null
   and r.media_cleared_at is not null and r.published_at is not null
$$;
revoke all on function public.sideworld_living_quest_resolve_v1(uuid) from public,anon,authenticated;
grant execute on function public.sideworld_living_quest_resolve_v1(uuid) to service_role;

-- The Studio server calls only after its full content/hash/media validation.
-- Approval timestamps must already exist from independent real approvals.
-- Generation CAS prevents lost updates (including A -> B -> A).
-- All pointer changes and audit events commit atomically. Historical releases
-- remain published so existing run IDs continue referencing the exact snapshot.
create function public.sideworld_living_quest_promote_v1(
 p_actor uuid,p_draft uuid,p_candidate uuid,p_expected_hash text,p_expected_generation bigint
) returns jsonb language plpgsql security definer set search_path='' as $$
declare
 d canon.quest_drafts;
 r canon.quest_releases;
 q canon.quest_publications;
 next_generation bigint;
 entry_id uuid;
 previous_id uuid;
begin
 if p_actor is null or not exists(select 1 from shared.user_roles
  where user_id=p_actor and role::text in ('OWNER','ADMIN')) then
  return jsonb_build_object('kind','unavailable');
 end if;
 if p_expected_hash is null or p_expected_hash !~ '^[0-9a-f]{64}$'
  or p_expected_generation is null or p_expected_generation<0
  then return jsonb_build_object('kind','invalid'); end if;
 -- Serializes first publish, subsequent promotion, rollback and fork by draft.
 select * into d from canon.quest_drafts where id=p_draft for update;
 if not found then return jsonb_build_object('kind','unavailable'); end if;
 select * into q from canon.quest_publications where draft_id=p_draft for update;
 if coalesce(q.generation,0)<>p_expected_generation then
  return jsonb_build_object('kind','conflict');
 end if;
 select * into r from canon.quest_releases where id=p_candidate and source_draft_id=p_draft for update;
 if not found then return jsonb_build_object('kind','unavailable'); end if;
 if r.engine_content_hash is distinct from p_expected_hash then
  return jsonb_build_object('kind','conflict');
 end if;
 if r.visibility not in ('private','published') or r.document->>'screenModelVersion' is distinct from '1'
  or r.editorial_approved_at is null or r.field_verified_at is null or r.media_cleared_at is null
  or (r.visibility='published' and r.published_at is null)
  then return jsonb_build_object('kind','approval_required'); end if;
 -- Only a reviewed successor may move forward; an already published snapshot
 -- can be selected for rollback. Never retire previous snapshots implicitly.
 if r.visibility='private' and (r.source_revision<>d.revision or
   exists(select 1 from canon.quest_releases x where x.source_draft_id=d.id
     and x.source_revision>r.source_revision))
  then return jsonb_build_object('kind','conflict'); end if;
 if q.current_release_id=r.id then
  return jsonb_build_object('kind','unchanged','entryReleaseId',q.entry_release_id,
    'releaseId',r.id,'generation',q.generation);
 end if;
 previous_id:=q.current_release_id;
 entry_id:=coalesce(q.entry_release_id,r.id);
 next_generation:=coalesce(q.generation,0)+1;
 if r.visibility='private' then
  update canon.quest_releases set visibility='published',published_at=now() where id=r.id;
 end if;
 insert into canon.quest_publications(draft_id,entry_release_id,current_release_id,generation)
 values(p_draft,entry_id,r.id,next_generation)
 on conflict(draft_id) do update set current_release_id=excluded.current_release_id,
   generation=excluded.generation,updated_at=now();
 insert into canon.quest_publication_events(draft_id,generation,previous_release_id,release_id,content_hash,actor_id)
 values(p_draft,next_generation,previous_id,r.id,r.engine_content_hash,p_actor);
 return jsonb_build_object('kind','promoted','entryReleaseId',entry_id,
   'releaseId',r.id,'generation',next_generation);
end $$;
revoke all on function public.sideworld_living_quest_promote_v1(uuid,uuid,uuid,text,bigint) from public,anon,authenticated;
grant execute on function public.sideworld_living_quest_promote_v1(uuid,uuid,uuid,text,bigint) to service_role;
commit;
