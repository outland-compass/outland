begin;
insert into player.creator_program(enabled,ends_at,invite_lifetime) values(true,now()+interval '7 days',interval '1 hour');
insert into player.creator_selection select catalog_metadata->>'slug',(catalog_metadata->>'previewReleaseId')::uuid from canon.quest_drafts where catalog_metadata->>'slug'<>'quest-3';
do $$
declare
 a uuid:=md5('1')::uuid; b uuid:=md5('2')::uuid; c uuid:=md5('3')::uuid;
 r uuid:=player.creator_catalog_release_v1('quest-1');
 j jsonb:='{"action":"apply","profile":{"name":"B","occupation":"guide","city":"Test","language":"en","country":"Test","interests":["share"]}}';
 token jsonb; v timestamptz;
begin
 assert not has_function_privilege('anon','public.sideworld_creator_v1(uuid,jsonb)','EXECUTE');
 assert not has_function_privilege('authenticated','player.creator_catalog_release_v1(text)','EXECUTE');
 assert public.sideworld_creator_v1(md5('5')::uuid,j)->>'error'='confirmation';
 assert public.sideworld_creator_v1(b,j)->>'state'='pending';
 assert public.sideworld_creator_v1(b,'{"action":"review"}')->>'error'='forbidden';
 assert public.sideworld_catalog_resolve_v1(b,'quest-1') is null;
 token:=public.sideworld_creator_v1(a,'{"action":"issue"}');
 j:=j||jsonb_build_object('invite',token->>'invite');
 assert public.sideworld_creator_v1(b,j)->>'state'='active';
 assert public.sideworld_creator_v1(c,j)->>'error'='invitation';
 assert not exists(select from player.creator_profiles where actor_id=c);
 assert public.sideworld_catalog_resolve_v1(b,'quest-1')=r;
 assert public.sideworld_catalog_resolve_v1(b,'quest-3') is null;
 update player.creator_profiles set expires_at=now() where actor_id=b;
 assert not player.can_use_release_v1(b,r);
 select updated_at into v from player.creator_profiles where actor_id=b;
 perform public.sideworld_creator_v1(a,jsonb_build_object('action','extend','target',b,'version',v,'until',now()+interval '2 days'));
 assert player.can_use_release_v1(b,r);
 update canon.quest_drafts set catalog_metadata=catalog_metadata-'approvedBy' where catalog_metadata->>'slug'='quest-1';
 assert not player.can_use_release_v1(b,r);
 insert into player.private_access values(b,r,null);
 select updated_at into v from player.creator_profiles where actor_id=b;
 perform public.sideworld_creator_v1(a,jsonb_build_object('action','revoke','target',b,'version',v));
 assert player.can_use_release_v1(b,r);
 assert not player.can_use_release_v1(b,player.creator_catalog_release_v1('quest-2'));
end $$;
rollback;
