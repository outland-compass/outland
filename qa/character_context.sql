begin read only;
do $$
declare
 fn regprocedure := 'public.sideworld_studio_character_context(uuid,uuid[])'::regprocedure;
 scope uuid := gen_random_uuid();
begin
 if has_function_privilege('anon',fn,'execute')
 or has_function_privilege('authenticated',fn,'execute')
 or not has_function_privilege('service_role',fn,'execute')
 then raise exception 'Unexpected character context grant'; end if;
 if not exists(select from pg_proc where oid=fn and prosecdef and provolatile='s'
               and 'search_path=""'=any(proconfig))
 then raise exception 'Unexpected character context boundary'; end if;
 if public.sideworld_studio_character_context(null,array[scope]) is distinct from '[]'::jsonb
 or public.sideworld_studio_character_context(scope,null) is distinct from '[]'::jsonb
 or public.sideworld_studio_character_context(scope,'{}') is distinct from '[]'::jsonb
 then raise exception 'Missing scope must not return characters'; end if;
end $$;
rollback;
