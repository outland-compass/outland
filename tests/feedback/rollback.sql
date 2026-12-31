do $$ begin
  if to_regprocedure('public.sideworld_adventure_feedback_v1(uuid,uuid,boolean,jsonb)') is not null or
     (select count(*) from player.adventure_feedback)<>4 then raise exception 'rollback lost data or left RPC'; end if;
end $$;
