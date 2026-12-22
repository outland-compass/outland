-- Isolated fixture only. Test ownership, authenticated access and mutations.
set role authenticated;
set request.jwt.claim.sub='00000000-0000-4000-a000-000000000002';
do $$
begin
 begin
  perform public.olympus_staging_console_v1('roster',null);
  raise exception 'other account accepted';
 exception when insufficient_privilege then null; end;
 begin
  perform id from olympus.agents;
  raise exception 'table exposed';
 exception when insufficient_privilege then null; end;
end $$;
set request.jwt.claim.sub='00000000-0000-4000-a000-000000000001';
select public.olympus_staging_console_v1('create','{"id":"tester","name":"Example","team":"qa","job":"Test","mandate":"Test"}');
select public.olympus_staging_console_v1('edit','{"id":"tester","expected":1,"operation":"draft","data":{"voice":"warm"}}');
do $$
begin
 if jsonb_array_length(public.olympus_staging_console_v1('roster',null)->'agents')<>36
  or public.olympus_staging_console_v1('history','"tester"')#>>'{0,profile,voice}' is distinct from 'warm' then raise exception 'read failed'; end if;
 begin
  perform public.olympus_staging_console_v1('edit','{"id":"tester","expected":2,"operation":"activate"}');
  raise exception 'activation allowed';
 exception when invalid_parameter_value then null; end;
end $$;
select public.olympus_staging_console_v1('edit','{"id":"tester","expected":2,"operation":"suspend"}');
reset role;
do $$
begin
 if (select count(*) from olympus.events where agent='tester' and actor='00000000-0000-4000-a000-000000000001')<>3
   or has_function_privilege('anon','public.olympus_staging_console_v1(text,jsonb)','execute')
   or pg_has_role('authenticated','olympus_console_executor','member') then raise exception 'ACL or audit failure'; end if;
end $$;
