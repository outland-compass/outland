-- Only after reverting the dependent Player deployment.
begin;
drop function if exists public.sideworld_player_page_hero_v1(uuid,uuid,text,uuid);
commit;
