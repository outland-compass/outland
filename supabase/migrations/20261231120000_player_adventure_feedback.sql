-- Private submissions only. No public reviews or edits to progress.
begin;
create table player.adventure_feedback (
  actor_id uuid not null references auth.users(id) on delete cascade,
  quest_id uuid not null references canon.quest_drafts(id),
  release_id uuid not null references canon.quest_releases(id),
  revision integer not null,
  play_id uuid not null,
  is_group boolean not null,
  sequence integer not null check (sequence >= 0),
  kind text not null check (kind in ('rating','report','pause')),
  stage text not null check (length(stage) between 1 and 64),
  scene_id text, puzzle_id text, locale text, build text,
  device text not null check (device in ('mobile','desktop')),
  stars smallint, reason text not null check (length(reason)<=100),
  note text not null check (length(note)<=600),
  contact boolean not null,
  -- Bounded, metadata-stripped JPEG. No storage URL or second write.
  photo_jpeg bytea check (photo_jpeg is null or (kind='report' and
    octet_length(photo_jpeg) between 4 and 262144 and
    substring(photo_jpeg from 1 for 3)=decode('ffd8ff','hex'))),
  tag uuid not null default gen_random_uuid(),
  updated_at timestamptz not null default now(),
  check (case when kind='rating' then stars is not null and stars between 1 and 5 and stage='complete'
    else stars is null and length(reason)>0 and (kind<>'pause' or stage<>'complete') end),
  -- One current rating per canonical quest. One response per step for a pause
  -- and per category at that step for reports. Retrying never creates duplicates.
  slot text generated always as (case when kind='rating' then 'current'
    else (case when is_group then 'g' else 's' end)||play_id::text||':'||sequence::text||
    (case when kind='report' then ':'||reason else '' end) end) stored,
  primary key (actor_id,quest_id,kind,slot)
);
alter table player.adventure_feedback enable row level security;
revoke all on player.adventure_feedback from public,anon,authenticated,service_role;

-- Called after Player verifies the current projection and validates answer choices.
create function public.sideworld_adventure_feedback_v1(p_actor uuid,p_play uuid,p_group boolean,p_data jsonb)
returns jsonb language plpgsql security definer set search_path='' as $$
declare
  run jsonb; quest uuid; rev integer; release uuid; seq integer;
  k text := p_data->>'kind'; a jsonb := p_data->'answer';
  prior uuid := (p_data->>'tag')::uuid; saved uuid; result jsonb;
begin
  if p_actor is null or p_play is null or p_group is null or k is null or
     k not in ('rating','report','pause') then raise exception 'invalid feedback'; end if;
  if p_group then
    -- Group runtime is optional. Do not depend on group tables for solo installs.
    if to_regprocedure('public.sideworld_group_get_v1(uuid,uuid)') is null then
      return jsonb_build_object('unavailable',true);
    end if;
    execute 'select public.sideworld_group_get_v1($1,$2)' into run using p_actor,p_play;
    seq := (run#>>'{progress,sequence}')::integer;
  else
    run := public.sideworld_player_run_get_v1(p_actor,p_play);
    seq := (run->>'sequence')::integer;
  end if;
  if (run->>'actorId')::uuid is distinct from p_actor or
     (run->>'accessMode') is distinct from 'private' or
     coalesce(run->>'status','') not in ('in_progress','completed') then
    return jsonb_build_object('unavailable',true);
  end if;
  release := (run->>'versionId')::uuid;
  select r.source_draft_id,r.source_revision into quest,rev from canon.quest_releases r where r.id=release;
  if quest is null or seq is null or seq is distinct from (p_data->>'sequence')::integer
     or release is distinct from (p_data->>'versionId')::uuid
     or (k='rating' and run->>'status'<>'completed') or (k='pause' and run->>'status'<>'in_progress') then
    return jsonb_build_object('conflict',true);
  end if;
  if a is null then
    if k<>'rating' then raise exception 'invalid read'; end if;
    select jsonb_build_object('answer',jsonb_build_object('stars',stars,'reason',reason,'note',note,'contact',contact),'tag',tag)
      into result from player.adventure_feedback
      where actor_id=p_actor and quest_id=quest and kind='rating';
    return jsonb_build_object('saved',result);
  end if;
  if prior is not null and (k<>'rating' or not exists (
      select 1 from player.adventure_feedback where actor_id=p_actor and quest_id=quest and kind=k and tag=prior
      for update)) then return jsonb_build_object('conflict',true); end if;
  insert into player.adventure_feedback as f
    (actor_id,quest_id,release_id,revision,play_id,is_group,sequence,kind,stage,scene_id,puzzle_id,locale,build,device,
     stars,reason,note,contact,photo_jpeg)
  values (p_actor,quest,release,rev,p_play,p_group,seq,k,p_data->>'stage',p_data->>'sceneId',p_data->>'puzzleId',
     p_data->>'locale',p_data->>'build',p_data->>'device',case when k='rating' then (a->>'stars')::smallint end,
     a->>'reason',a->>'note',(a->>'contact')::boolean,decode(p_data->>'image','base64'))
  on conflict (actor_id,quest_id,kind,slot) do update set
    (release_id,revision,play_id,is_group,sequence,stage,scene_id,puzzle_id,locale,build,device,
     stars,reason,note,contact,photo_jpeg,tag,updated_at)=
    (excluded.release_id,excluded.revision,excluded.play_id,excluded.is_group,excluded.sequence,excluded.stage,
     excluded.scene_id,excluded.puzzle_id,excluded.locale,excluded.build,excluded.device,excluded.stars,
     excluded.reason,excluded.note,excluded.contact,excluded.photo_jpeg,excluded.tag,excluded.updated_at)
    where k<>'rating' or f.tag=prior
  returning tag into saved;
  if saved is null then return jsonb_build_object('conflict',true); end if;
  return jsonb_build_object('saved',jsonb_build_object('tag',saved,'answer',a));
end $$;
revoke all on function public.sideworld_adventure_feedback_v1(uuid,uuid,boolean,jsonb) from public,anon,authenticated;
grant execute on function public.sideworld_adventure_feedback_v1(uuid,uuid,boolean,jsonb) to service_role;
commit;
