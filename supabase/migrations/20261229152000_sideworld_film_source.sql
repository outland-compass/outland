-- Service-only locator. The existing film RPC remains the sole entitlement check.
create function public.sideworld_player_film_source_v1(p_actor uuid,p_run_id uuid)
returns uuid language sql stable security definer set search_path=''
as $$
  with granted as materialized (
    select public.sideworld_player_film_v1(p_actor,p_run_id) as film
  )
  select src.id
  from granted g
  join canon.quest_releases dst on dst.id=(g.film->>'releaseId')::uuid
  join canon.quest_prologue_films f on f.release_id=dst.id and f.enabled
    and f.engine_hash=dst.engine_content_hash
  join canon.quest_releases src on src.source_draft_id=dst.source_draft_id
    and src.source_revision<=dst.source_revision
  join canon.quest_prologue_films sf on sf.release_id=src.id and sf.enabled
    and sf.engine_hash=src.engine_content_hash
    and sf.movie_sha=f.movie_sha and sf.captions_sha=f.captions_sha
  join storage.objects movie on movie.bucket_id='sideworld-prologue-films'
    and movie.name=src.id::text||'/'||f.movie_sha||'.mp4'
  join storage.objects captions on captions.bucket_id=movie.bucket_id
    and captions.name=src.id::text||'/'||f.captions_sha||'.vtt'
  where g.film->>'movie'=dst.id::text||'/'||f.movie_sha||'.mp4'
    and g.film->>'captions'=dst.id::text||'/'||f.captions_sha||'.vtt'
  order by (src.id=dst.id) desc,src.source_revision desc,src.id
  limit 1
$$;
revoke all on function public.sideworld_player_film_source_v1(uuid,uuid) from public,anon,authenticated;
grant execute on function public.sideworld_player_film_source_v1(uuid,uuid) to service_role;
