-- No writes or reads of player ratings. Inherit the validated submission shape,
-- including the generated idempotency slot, but scope QA ratings to a release.
begin;
create table player.qa_adventure_feedback (
  like player.adventure_feedback including defaults including generated including constraints,
  primary key (actor_id,release_id,kind,slot),
  foreign key (actor_id) references auth.users(id) on delete cascade,
  foreign key (release_id) references canon.quest_releases(id),
  foreign key (quest_id) references canon.quest_drafts(id),
  check (not is_group and kind in ('rating','report'))
);
alter table player.qa_adventure_feedback enable row level security;
revoke all on player.qa_adventure_feedback from public,anon,authenticated,service_role;

-- The server verifies the scene cookie or private_qa run, then projects the
-- earned step. Ephemeral QA sessions have no player.quest_runs row.
create function public.sideworld_qa_adventure_feedback_v1(
  p_actor uuid,p_play uuid,p_group boolean,p_data jsonb
) returns jsonb language plpgsql security definer set search_path='' as $$
declare
  rel uuid := (p_data->>'versionId')::uuid;
  quest uuid;
  rev integer;
  k text := p_data->>'kind';
  a jsonb := p_data->'answer';
  prior uuid := (p_data->>'tag')::uuid;
  saved uuid;
  result jsonb;
  public_slug text;
begin
  if p_actor is null or p_play is null or p_group is distinct from false
    or k is null or k not in ('rating','report')
    or (k='rating' and p_data->>'stage' is distinct from 'complete')
    or player.can_use_release_v1(p_actor,rel) is not true then
    return jsonb_build_object('unavailable',true);
  end if;
  select source_draft_id,source_revision into quest,rev
    from canon.quest_releases where id=rel and visibility in ('private','private_qa');
  if quest is null then return jsonb_build_object('unavailable',true); end if;

  if a is null then
    if k<>'rating' then raise exception 'invalid read'; end if;
    select jsonb_build_object('answer',jsonb_build_object('stars',stars,'reason',reason,'note',note,'contact',contact),'tag',tag)
      into result from player.qa_adventure_feedback
      where actor_id=p_actor and release_id=rel and kind='rating';
    -- QA runs are absent from My Adventures. Never share a preview or a run URL.
    select d.catalog_metadata->>'slug' into public_slug from canon.quest_drafts d
      where d.id=quest and player.creator_catalog_release_v1(d.catalog_metadata->>'slug')=rel;
    return jsonb_build_object('saved',result,'catalogSlug',public_slug);
  end if;
  if prior is not null and (k<>'rating' or not exists (
    select 1 from player.qa_adventure_feedback
      where actor_id=p_actor and release_id=rel and kind=k and tag=prior for update
  )) then return jsonb_build_object('conflict',true); end if;

  insert into player.qa_adventure_feedback as f
    (actor_id,quest_id,release_id,revision,play_id,is_group,sequence,kind,stage,scene_id,puzzle_id,locale,build,device,
     stars,reason,note,contact,photo_jpeg)
  values (p_actor,quest,rel,rev,p_play,false,(p_data->>'sequence')::int,k,p_data->>'stage',p_data->>'sceneId',
    p_data->>'puzzleId',p_data->>'locale',p_data->>'build',p_data->>'device',
    case when k='rating' then (a->>'stars')::smallint end,a->>'reason',a->>'note',
    (a->>'contact')::boolean,decode(p_data->>'image','base64'))
  on conflict (actor_id,release_id,kind,slot) do update set
    (revision,play_id,sequence,stage,scene_id,puzzle_id,locale,build,device,stars,reason,note,contact,photo_jpeg,tag,updated_at)=
    (excluded.revision,excluded.play_id,excluded.sequence,excluded.stage,excluded.scene_id,excluded.puzzle_id,
     excluded.locale,excluded.build,excluded.device,excluded.stars,excluded.reason,excluded.note,excluded.contact,
     excluded.photo_jpeg,excluded.tag,excluded.updated_at)
    where k<>'rating' or f.tag=prior
  returning tag into saved;
  if saved is null then return jsonb_build_object('conflict',true); end if;
  return jsonb_build_object('saved',jsonb_build_object('tag',saved,'answer',a));
end $$;
revoke all on function public.sideworld_qa_adventure_feedback_v1(uuid,uuid,boolean,jsonb) from public,anon,authenticated;
grant execute on function public.sideworld_qa_adventure_feedback_v1(uuid,uuid,boolean,jsonb) to service_role;
commit;
