begin;
do $$
begin
 if has_function_privilege('anon','public.sideworld_studio_quest_relationships(uuid)','execute')
 or has_function_privilege('authenticated','public.sideworld_studio_quest_relationships(uuid)','execute')
 or not has_function_privilege('service_role','public.sideworld_studio_quest_relationships(uuid)','execute')
 then raise exception 'Unexpected relationship grant'; end if;
 if public.sideworld_studio_quest_relationships(null) <> '[]'::jsonb
 then raise exception 'Missing scope must not return edges'; end if;
end $$;
rollback;
