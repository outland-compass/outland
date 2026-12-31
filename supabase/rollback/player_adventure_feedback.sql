-- Disable collection first. Preserve any submissions on rollback.
begin;
drop function public.sideworld_adventure_feedback_v1(uuid,uuid,boolean,jsonb);
do $$ begin
  if not exists (select from player.adventure_feedback) then
    drop table player.adventure_feedback;
  end if;
end $$;
commit;
