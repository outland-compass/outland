begin;
do $test$
declare
 u uuid; f uuid; c uuid; a uuid:=gen_random_uuid(); result jsonb;
 v jsonb:='{"locale":"en","direction":"Test","provider":"fixture","voiceId":"a","model":"mock","referenceId":"asset","rightsEvidence":"license","settings":{}}';
 fn text:='public.sideworld_studio_voice(uuid,uuid,uuid,text,integer,jsonb)';
begin
 if has_function_privilege('anon',fn,'execute') or has_function_privilege('authenticated',fn,'execute')
    or not has_function_privilege('service_role',fn,'execute') then raise exception 'Unexpected grants'; end if;
 insert into universe.universes(slug,name) values('voice-'||a,'Test') returning id into u;
 insert into canon.franchises(universe_id,slug,name) values(u,'fixture','Test') returning id into f;
 insert into canon.characters(franchise_id,slug,name,voice_profile) values(f,'fixture','Test','{"tone":"keep"}') returning id into c;
 if public.sideworld_studio_voice(c,u,a,'read',0,null) is not null then raise exception 'Scope'; end if;
 if public.sideworld_studio_voice(c,f,a,'approve',0,null) is not null then raise exception 'No draft'; end if;
 result:=public.sideworld_studio_voice(c,f,a,'draft',0,v);
 if result->'draft' is distinct from v then raise exception 'Draft'; end if;
 if public.sideworld_studio_voice(c,f,a,'approve',0,null) is not null then raise exception 'Stale'; end if;
 result:=public.sideworld_studio_voice(c,f,a,'approve',1,null);
 if result#>>'{active,status}' is distinct from 'approved' then raise exception 'Approve'; end if;
 result:=public.sideworld_studio_voice(c,f,a,'draft',2,v||'{"voiceId":"b"}');
 if result#>>'{active,voiceId}' is distinct from 'a' then raise exception 'Overwrite'; end if;
 result:=public.sideworld_studio_voice(c,f,a,'retire',3,null);
 if result->'active' is distinct from 'null'::jsonb or result#>>'{draft,voiceId}' is distinct from 'b' then raise exception 'Retire'; end if;
 if (select voice_profile->>'tone' from canon.characters where id=c) is distinct from 'keep' then raise exception 'Legacy'; end if;
end $test$;
rollback;
