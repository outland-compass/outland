begin;
-- One first quest per creator. A returned idea can be revised, a forwarded one is immutable.
create table if not exists player.creator_proposals(
 actor_id uuid primary key references player.creator_profiles(actor_id) on delete cascade,
 id uuid not null unique default gen_random_uuid(),
 city text not null check(length(city) between 1 and 80),
 story text not null check(length(story) between 1 and 800),
 places text not null check(length(places) between 1 and 350),
 clue text not null check(length(clue) between 1 and 350),
 state text not null default 'submitted' check(state in ('submitted','returned','forwarded')),
 revision int not null default 1,
 reviewed_by uuid,
 updated_at timestamptz not null default now()
);
alter table player.creator_proposals enable row level security;
revoke all on player.creator_proposals from public,anon,authenticated,service_role;

create function player.creator_dashboard_v2(p_actor uuid,p_request jsonb)
returns jsonb language plpgsql security definer set search_path='' as $$
declare
 op text:=p_request->>'action';
 own boolean:=exists(select from olympus.founder f join shared.user_roles r on f.id=r.user_id
                     where f.id=p_actor and r.role::text='OWNER');
 res jsonb;
 idea jsonb:=p_request->'idea';
 reviewing boolean:=op in ('review','forward','return','issue','cancel','note','approve','decline','revoke','extend');
begin
 if op in ('forward','return','propose') then
   res:=public.sideworld_creator_v1(p_actor,'{"action":"read"}');
   if res ? 'error' then return res; end if;
   if op='propose' then
     perform from player.creator_profiles c join player.creator_program g on g.enabled
       where c.actor_id=p_actor and c.state='active' and c.expires_at>now() for update of c;
     if not found then return '{"error":"forbidden"}'; end if;
     if jsonb_typeof(idea) is distinct from 'object' then return '{"error":"invalid"}'; end if;
     if exists(select from (values ('city',80),('story',800),('places',350),('clue',350)) f(k,n)
       where jsonb_typeof(idea->k) is distinct from 'string' or length(idea->>k)>n or (idea->>k) !~ '[^[:space:]]')
       or (idea-array['city','story','places','clue'])<>'{}'::jsonb then return '{"error":"invalid"}'; end if;
     if p_request->>'revision'='0' then
      insert into player.creator_proposals(actor_id,city,story,places,clue)
       values(p_actor,idea->>'city',idea->>'story',idea->>'places',idea->>'clue') on conflict do nothing;
     else
      update player.creator_proposals set city=idea->>'city',story=idea->>'story',places=idea->>'places',clue=idea->>'clue',
       state='submitted',revision=revision+1,updated_at=now(),reviewed_by=null
       where actor_id=p_actor and state='returned' and revision::text=p_request->>'revision';
     end if;
   else
     if not own then return '{"error":"forbidden"}';end if;
     update player.creator_proposals set state=case op when 'forward' then 'forwarded' else 'returned' end,
      revision=revision+1,updated_at=now(),reviewed_by=p_actor
      where id::text=p_request->>'id' and revision::text=p_request->>'revision'
       and state='submitted' and actor_id<>p_actor;
   end if;
   if not found then return '{"error":"conflict"}';end if;
   if reviewing then res:=public.sideworld_creator_v1(p_actor,'{"action":"review"}'); end if;
 else
   res:=public.sideworld_creator_v1(p_actor,p_request);
 end if;
 if res ? 'error' then return res; end if;
 if own and res ? 'people' then
  return res||jsonb_build_object('proposals',coalesce((select jsonb_agg(to_jsonb(q)-'reviewed_by' order by updated_at desc)
    from player.creator_proposals q where actor_id<>p_actor),'[]'));
 end if;
 return res||jsonb_build_object('proposal',(select to_jsonb(q)-'actor_id'-'reviewed_by' from player.creator_proposals q where actor_id=p_actor));
end $$;
revoke all on function player.creator_dashboard_v2(uuid,jsonb) from public,anon,authenticated;
grant execute on function player.creator_dashboard_v2(uuid,jsonb) to service_role;
create function public.sideworld_creator_v2(p_actor uuid,p_request jsonb)
returns jsonb language sql security invoker set search_path=''
return player.creator_dashboard_v2(p_actor,p_request);
revoke all on function public.sideworld_creator_v2(uuid,jsonb) from public,anon,authenticated;
grant execute on function public.sideworld_creator_v2(uuid,jsonb) to service_role;

create function player.creator_briefs() returns jsonb language plpgsql security definer set search_path='' as $$
begin
 perform olympus.founder_roster();
 return coalesce((select jsonb_agg(jsonb_build_object('city',city,'story',story,'places',places,'clue',clue,
   'baseline',encode(sha256(convert_to(jsonb_build_array(id,revision,city,story,places,clue)::text,'UTF8')),'hex'))
   order by updated_at desc) from player.creator_proposals where state='forwarded'),'[]');
end $$;
revoke all on function player.creator_briefs() from public,anon,service_role;
grant execute on function player.creator_briefs() to authenticated;
create function public.olympus_creator_briefs() returns jsonb language sql security invoker set search_path=''
return player.creator_briefs();
revoke all on function public.olympus_creator_briefs() from public,anon,service_role;
grant execute on function public.olympus_creator_briefs() to authenticated;
commit;
