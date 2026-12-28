-- Disable both flags first. Preserve submitted work.
begin;
drop function public.olympus_creator_briefs();
drop function olympus.creator_briefs();
drop function public.sideworld_creator_v2(uuid,jsonb);
drop function player.creator_dashboard_v2(uuid,jsonb);
do $$ begin
 if not exists(select from player.creator_proposals) then drop table player.creator_proposals; end if;
end $$;
commit;
