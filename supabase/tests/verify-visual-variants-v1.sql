begin;
do $$
declare fn regprocedure;
begin
 foreach fn in array array['public.sideworld_visual_context(uuid,integer,uuid)'::regprocedure,
 'public.sideworld_variant_pin(uuid,integer,text,uuid,text,text,uuid[])'::regprocedure,
 'public.sideworld_variant_register(uuid,text,integer,text,text,uuid,text,text,text)'::regprocedure] loop
 if has_function_privilege('anon',fn,'execute') or has_function_privilege('authenticated',fn,'execute')
 or not has_function_privilege('service_role',fn,'execute') then raise exception 'Invalid grants %',fn; end if;
 end loop;
 if not (select relrowsecurity from pg_class where oid='canon.quest_visual_profiles'::regclass)
 then raise exception 'RLS required'; end if;
 if public.sideworld_visual_context(gen_random_uuid(),1) <> '{"visualProfile":"default","pins":[]}'::jsonb
 then raise exception 'Unexpected default'; end if;
end $$;
rollback;
