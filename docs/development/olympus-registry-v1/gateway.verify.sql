-- Disposable cluster only. No real channel tokens or identities.
insert into olympus_gateway.channel(fingerprint,expires_at) values(sha256(convert_to(repeat('f',64),'UTF8')),now()+interval '1 hour');
set role anon;
do $$
begin
 begin
  perform public.olympus_gateway_staging_v1('{}');
  raise exception 'missing proof accepted';
 exception when insufficient_privilege then null; end;
 begin
  perform id from olympus.agents;
  raise exception 'exposed roster';
 exception when insufficient_privilege then null; end;
end $$;
select set_config('request.headers',jsonb_build_object('x-olympus-channel',repeat('f',64))::text,false) is not null;
do $$
declare r jsonb;
begin
 r:=public.olympus_gateway_staging_v1(jsonb_build_object('mode','rehearsal','nonce',repeat('0',36)));
 if (r->>'checked')::int is distinct from 105 or (r->>'allowed')::int is distinct from 0 then raise exception 'baseline'; end if;
end $$;
reset role;
update olympus.agents set approval='approved',state='active',published=1 where id='sample1';
insert into olympus.permissions values('sample1',repeat('a',64),'get_franchise_context','demo/test','',1);
set role anon;
do $$
declare p jsonb:=jsonb_build_object('agent','sample1','capability','get_franchise_context','nonce',repeat('1',36),
 'credentialHash',repeat('a',64),'franchise','demo/test','draft','');
begin
 if public.olympus_gateway_staging_v1(p)->>'allow' is distinct from 'true'
 or public.olympus_gateway_staging_v1(p||'{"franchise":"other/test"}')->>'allow' is distinct from 'false'
 or public.olympus_gateway_staging_v1(p||'{"capability":"execute"}')->>'allow' is distinct from 'false'
 then raise exception 'decision contract'; end if;
end $$;
reset role;
select olympus.edit('sample1',1,'suspend','{}');
update olympus_gateway.channel set expires_at=now()-interval '1 hour';
set role anon;
do $$
begin
 begin
  perform public.olympus_gateway_staging_v1('{}');
  raise exception 'expired proof accepted';
 exception when insufficient_privilege then null; end;
end $$;
reset role;
