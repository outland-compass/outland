do $$
declare
 actor uuid:=gen_random_uuid(); other_actor uuid:=gen_random_uuid(); quest uuid:=gen_random_uuid();
 rel uuid:=gen_random_uuid(); rel2 uuid:=gen_random_uuid(); play uuid:=gen_random_uuid();
 other_play uuid:=gen_random_uuid(); v jsonb; body jsonb; before_runs jsonb; rating jsonb; role_name text;
begin
 foreach role_name in array array['anon','authenticated','service_role'] loop
  if has_table_privilege(role_name,'player.adventure_feedback','SELECT,INSERT,UPDATE,DELETE') or
   has_function_privilege(role_name,'public.sideworld_adventure_feedback_v1(uuid,uuid,boolean,jsonb)','execute')
     is distinct from (role_name='service_role') then raise exception 'grant mismatch'; end if;
 end loop;
 if not (select relrowsecurity from pg_class where oid='player.adventure_feedback'::regclass) then raise exception 'missing RLS'; end if;
 insert into auth.users values(actor),(other_actor);
 insert into canon.quest_drafts values(quest);
 insert into canon.quest_releases values(rel,quest,1),(rel2,quest,2);
 insert into player.quest_runs values(play,actor,rel,7,'completed','private'),(other_play,actor,rel2,8,'in_progress','private');
 body:=jsonb_build_object('versionId',rel,'sequence',7,'stage','complete','kind','rating','device','mobile');
 rating:='{"answer":{"stars":5,"reason":"Story","note":"Great","contact":false}}';
 if not (public.sideworld_adventure_feedback_v1(other_actor,play,false,body) ? 'unavailable') then raise exception 'actor'; end if;
 if not (public.sideworld_adventure_feedback_v1(actor,play,true,body) ? 'unavailable') then raise exception 'missing group'; end if;
 v:=public.sideworld_adventure_feedback_v1(actor,play,false,body||rating);
 if v#>>'{saved,tag}' is null or public.sideworld_adventure_feedback_v1(actor,play,false,body) is distinct from v
   then raise exception 'rating readback'; end if;
 if not (public.sideworld_adventure_feedback_v1(actor,play,false,body||rating) ? 'conflict') then raise exception 'duplicate'; end if;
 body:=body||jsonb_build_object('versionId',rel2,'sequence',8,'tag',v#>>'{saved,tag}');
 if not (public.sideworld_adventure_feedback_v1(actor,other_play,false,body||rating) ? 'conflict') then raise exception 'unfinished'; end if;
 update player.quest_runs set status='completed' where id=other_play;
 perform public.sideworld_adventure_feedback_v1(actor,other_play,false,body||rating);
 if not (public.sideworld_adventure_feedback_v1(actor,other_play,false,body||rating) ? 'conflict') or
    (select count(*) from player.adventure_feedback where revision=2)<>1 then raise exception 'stale edit'; end if;
 update player.quest_runs set status='in_progress' where id=other_play;
 select jsonb_agg(q order by id) into before_runs from player.quest_runs q;
 body:=(body-'tag')||'{"kind":"report","stage":"puzzle","image":"/9j/2Q==","answer":{"stars":0,"reason":"Wrong location","note":"Closed","contact":false}}'::jsonb;
 perform public.sideworld_adventure_feedback_v1(actor,other_play,false,body);
 perform public.sideworld_adventure_feedback_v1(actor,other_play,false,body);
 perform public.sideworld_adventure_feedback_v1(actor,other_play,false,(body-'image')||'{"kind":"pause"}'::jsonb);
 if (select count(*) from player.adventure_feedback)<>3 or (select count(photo_jpeg) from player.adventure_feedback)<>1
   or (select jsonb_agg(q order by id) from player.quest_runs q) is distinct from before_runs then raise exception 'isolation'; end if;
end $$;

-- Simulate a later install of the optional group RPC. No group grants or tables required.
create function public.sideworld_group_get_v1(uuid,uuid) returns jsonb language sql as $$
 select jsonb_build_object('actorId',actor,'versionId',release,'progress',jsonb_build_object('sequence',sequence),
   'status',status,'accessMode',visibility) from player.quest_runs where actor=$1 and id=$2
$$;
do $$
declare q player.quest_runs; body jsonb;
begin
 select * into strict q from player.quest_runs where status='in_progress';
 body:=jsonb_build_object('kind','pause','stage','puzzle','device','desktop','versionId',q.release,'sequence',q.sequence,
   'answer','{"stars":0,"reason":"Weather","note":"","contact":false}'::jsonb);
 if not (public.sideworld_adventure_feedback_v1(q.actor,q.id,true,body) ? 'saved') or
   not (public.sideworld_adventure_feedback_v1(gen_random_uuid(),q.id,true,body) ? 'unavailable') or
   not (public.sideworld_adventure_feedback_v1(q.actor,q.id,true,body||'{"sequence":0}'::jsonb) ? 'conflict') then
   raise exception 'group isolation'; end if;
 update player.quest_runs set visibility='private_qa' where id=q.id;
 if not (public.sideworld_adventure_feedback_v1(q.actor,q.id,false,body) ? 'unavailable') then raise exception 'QA'; end if;
end $$;

-- Same actor and release, separate QA run with no persisted progress.
do $$
declare
  q player.adventure_feedback; play uuid:=gen_random_uuid(); role_name text;
  body jsonb; ans jsonb; v jsonb; prior jsonb; before_runs jsonb; before_feedback jsonb;
begin
  foreach role_name in array array['anon','authenticated','service_role'] loop
    if has_table_privilege(role_name,'player.qa_adventure_feedback','SELECT,INSERT,UPDATE,DELETE') or
       has_function_privilege(role_name,'public.sideworld_qa_adventure_feedback_v1(uuid,uuid,boolean,jsonb)','execute')
       is distinct from (role_name='service_role') then raise exception 'QA grants'; end if;
  end loop;
  if not (select relrowsecurity from pg_class where oid='player.qa_adventure_feedback'::regclass)
    then raise exception 'QA RLS'; end if;
  select * into strict q from player.adventure_feedback where kind='rating';
  select jsonb_agg(r order by id) into before_runs from player.quest_runs r;
  select jsonb_agg(r order by tag) into before_feedback from player.adventure_feedback r;
  body:=jsonb_build_object('versionId',q.release_id,'sequence',18,'stage','complete','kind','rating','device','mobile');
  ans:='{"answer":{"stars":2,"reason":"Story","note":"QA","contact":false}}';
  if public.sideworld_qa_adventure_feedback_v1(q.actor_id,play,false,body) is distinct from '{"saved":null,"catalogSlug":null}'::jsonb
    or not (public.sideworld_qa_adventure_feedback_v1(gen_random_uuid(),play,false,body||ans) ? 'unavailable')
    or not (public.sideworld_qa_adventure_feedback_v1(q.actor_id,play,true,body||ans) ? 'unavailable')
    or not (public.sideworld_qa_adventure_feedback_v1(q.actor_id,play,false,body||ans||jsonb_build_object('tag',q.tag)) ? 'conflict')
    then raise exception 'QA boundaries'; end if;
  update canon.quest_drafts set catalog_metadata='{"slug":"public-trail"}' where id=q.quest_id;
  if public.sideworld_qa_adventure_feedback_v1(q.actor_id,play,false,body)->>'catalogSlug'
    is distinct from 'public-trail' then raise exception 'QA public share'; end if;
  v:=public.sideworld_qa_adventure_feedback_v1(q.actor_id,play,false,body||ans);
  if v#>>'{saved,tag}' is null or public.sideworld_qa_adventure_feedback_v1(q.actor_id,gen_random_uuid(),false,body)->'saved' is distinct from v->'saved'
    then raise exception 'QA read'; end if;
  prior:=jsonb_build_object('tag',v#>>'{saved,tag}');
  perform public.sideworld_qa_adventure_feedback_v1(q.actor_id,play,false,body||prior||jsonb_set(ans,'{answer,stars}','3'));
  if not (public.sideworld_qa_adventure_feedback_v1(q.actor_id,play,false,body||prior||ans) ? 'conflict')
    or (select count(*) from player.qa_adventure_feedback where stars=3)<>1 then raise exception 'QA edit'; end if;
  body:=body||'{"kind":"report","stage":"puzzle","answer":{"stars":0,"reason":"Suggest an improvement","note":"Improve clue","contact":false}}'::jsonb;
  perform public.sideworld_qa_adventure_feedback_v1(q.actor_id,play,false,body);
  perform public.sideworld_qa_adventure_feedback_v1(q.actor_id,play,false,body);
  if (select count(*) from player.qa_adventure_feedback)<>2
    or (select jsonb_agg(r order by id) from player.quest_runs r) is distinct from before_runs
    or (select jsonb_agg(r order by tag) from player.adventure_feedback r) is distinct from before_feedback
    then raise exception 'QA isolation'; end if;
end $$;
