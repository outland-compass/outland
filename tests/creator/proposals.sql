begin;
insert into player.creator_program(enabled,ends_at,invite_lifetime) values(true,now()+interval '7 days',interval '1 hour');
insert into shared.user_roles values(md5('3')::uuid,'ADMIN');
do $$
declare
 a uuid:=md5('1')::uuid; b uuid:=md5('2')::uuid; c uuid:=md5('3')::uuid;
 j jsonb:='{"action":"apply","profile":{"name":"B","occupation":"guide","city":"Test","language":"en","country":"Test","interests":["create"]}}';
 p jsonb:='{"action":"propose","revision":0,"idea":{"city":"Test","story":"story","places":"bridge","clue":"clock"}}';
 r jsonb; f jsonb;
begin
 assert not has_function_privilege('authenticated','public.sideworld_creator_v2(uuid,jsonb)','EXECUTE');
 assert not has_table_privilege('authenticated','player.creator_proposals','SELECT');
 assert not has_function_privilege('anon','public.olympus_creator_briefs()','EXECUTE');
 begin perform public.olympus_creator_briefs(); raise exception 'unguarded'; exception when insufficient_privilege then null; end;
 perform set_config('test.founder','yes',true);
 assert public.sideworld_creator_v2(b,j)->>'state'='pending';
 assert public.sideworld_creator_v2(b,p)->>'error'='forbidden';
 j:=j||jsonb_build_object('invite',public.sideworld_creator_v1(a,'{"action":"issue"}')->>'invite');
 assert public.sideworld_creator_v2(b,j)->>'state'='active';
 assert public.sideworld_creator_v2(b,jsonb_set(p,'{idea,story}','" "'))->>'error'='invalid';
 r:=public.sideworld_creator_v2(b,p)->'proposal';
 assert r->>'state'='submitted';
 assert public.sideworld_creator_v2(b,p)->>'error'='conflict';
 assert not (public.sideworld_creator_v2(c,'{"action":"review"}')?'proposals');
 assert public.sideworld_creator_v2(a,'{"action":"review"}')->'proposals'->0->>'id'=r->>'id';
 f:=jsonb_build_object('action','forward','revision',1,'id',r->>'id');
 assert public.sideworld_creator_v2(c,f)->>'error'='forbidden';
 assert public.sideworld_creator_v2(b,f)->>'error'='forbidden';
 assert public.sideworld_creator_v2(a,f||'{"action":"return"}')->'proposals'->0->>'state'='returned';
 assert public.sideworld_creator_v2(b,p||'{"revision":2}')->'proposal'->>'state'='submitted';
 assert public.sideworld_creator_v2(a,f)->>'error'='conflict';
 assert public.olympus_creator_briefs()='[]'::jsonb;
 f:=f||'{"revision":3}';
 assert public.sideworld_creator_v2(a,f)->'proposals'->0->>'state'='forwarded';
 assert public.sideworld_creator_v2(a,f)->>'error'='conflict';
 r:=public.olympus_creator_briefs()->0;
 assert length(r->>'baseline')=64 and r-'baseline'=p->'idea';
end $$;
rollback;
