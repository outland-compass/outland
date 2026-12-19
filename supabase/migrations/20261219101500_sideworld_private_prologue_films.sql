-- Private presentation sidecar. Never update quest_releases or existing runs.
insert into storage.buckets(id,name,public,file_size_limit,allowed_mime_types)
values ('sideworld-prologue-films','sideworld-prologue-films',false,33554432,array['video/mp4','text/vtt']);

create table canon.quest_prologue_films (
  release_id uuid primary key references canon.quest_releases(id),
  engine_hash text not null check(engine_hash ~ '^[0-9a-f]{64}$'),
  movie_sha text not null check(movie_sha ~ '^[0-9a-f]{64}$'),
  captions_sha text not null check(captions_sha ~ '^[0-9a-f]{64}$'),
  master_sha text not null check(master_sha ~ '^[0-9a-f]{64}$'),
  story_prefix text[] not null check(cardinality(story_prefix) between 1 and 12 and array_position(story_prefix,null) is null),
  duration_ms integer not null check(duration_ms between 1 and 300000),
  enabled boolean not null default false,
  created_at timestamptz not null default now()
);
alter table canon.quest_prologue_films enable row level security;
revoke all on canon.quest_prologue_films from public, anon, authenticated, service_role;

-- Only the authenticated server may resolve object keys. Recheck on every request.
create function public.sideworld_player_film_v1(p_actor uuid,p_run_id uuid)
returns jsonb language sql stable security definer set search_path='' as $$
  select jsonb_build_object('releaseId',r.id,'movie',r.id::text||'/'||f.movie_sha||'.mp4',
    'captions',r.id::text||'/'||f.captions_sha||'.vtt','durationMs',f.duration_ms,
    'storyPrefix',f.story_prefix)
  from player.quest_runs q
  join canon.quest_releases r on r.id=q.release_id and r.engine_content_hash=q.engine_content_hash
  join canon.quest_prologue_films f on f.release_id=r.id and f.engine_hash=r.engine_content_hash
  where q.id=p_run_id and q.actor_id=p_actor and player.can_use_release_v1(p_actor,r.id)
    and f.enabled and exists(select 1 from storage.buckets b where b.id='sideworld-prologue-films' and not b.public)
    and (r.document->'scenes'->0->'screens'->cardinality(f.story_prefix)->>'id') is not null
    and not exists (
      select 1 from unnest(f.story_prefix) with ordinality as prefix(id,n)
      cross join lateral (select r.document->'scenes'->0->'screens'->(n::int-1) as screen) s
      where screen->>'id' is distinct from prefix.id or screen->>'kind' is distinct from 'story'
        or (screen - array['id','kind','messages','hero']) <> '{}'::jsonb
        or coalesce(jsonb_array_length(screen->'messages'),0)=0
        or exists (select 1 from jsonb_array_elements(screen->'messages') m
          where m->>'type' is distinct from 'narration' or (m - array['type','text']) <> '{}'::jsonb)
    )
$$;
revoke all on function public.sideworld_player_film_v1(uuid,uuid) from public,anon,authenticated;
grant execute on function public.sideworld_player_film_v1(uuid,uuid) to service_role;
