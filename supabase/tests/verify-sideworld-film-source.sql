-- Safe for empty and populated databases. No test users or production writes.
do $$
begin
  if has_function_privilege('anon','public.sideworld_player_film_source_v1(uuid,uuid)','EXECUTE')
    or has_function_privilege('authenticated','public.sideworld_player_film_source_v1(uuid,uuid)','EXECUTE')
    or not has_function_privilege('service_role','public.sideworld_player_film_source_v1(uuid,uuid)','EXECUTE')
    or public.sideworld_player_film_source_v1(null,null) is not null
  then raise exception 'film source access check failed'; end if;
end $$;
