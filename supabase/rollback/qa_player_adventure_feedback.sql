-- Revert QA UI first. Keep collected QA evidence.
begin;
drop function public.sideworld_qa_adventure_feedback_v1(uuid,uuid,boolean,jsonb);
do $$ begin
  if not exists (select from player.qa_adventure_feedback) then
    drop table player.qa_adventure_feedback;
  end if;
end $$;
commit;
