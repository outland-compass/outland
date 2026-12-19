begin;
do $$
begin
 if (select count(*) from olympus.agents)<>2 or (select count(*) from olympus.events)<>5
    or (select count(*) from olympus.permissions)<>1
    or (select profile->>'voice' from olympus.versions where agent='first' and version=3) is distinct from 'sample'
    or not exists(select 1 from olympus.agents where id='second' and state='suspended' and policy_epoch=2)
    or pg_has_role('olympus_decision_service','olympus_policy_reader','member') then
   raise exception 'bad restore or role inheritance';
 end if;
end $$;
set local role olympus_decision_service;
do $$
begin
 if olympus.decision('first',repeat('b',64),'read','test/fixture','') is distinct from 1
   or olympus.decision('second',repeat('b',64),'read','test/fixture','') is not null
   or olympus.decision('first',repeat('b',64),'read','test/fixture','other') is not null
   or olympus.decision('first',repeat('b',64),'commit','test/fixture','') is not null then
   raise exception 'decision mismatch';
 end if;
 begin
   perform client_hash from olympus.permissions;
   raise exception 'permission dump allowed';
 exception when insufficient_privilege then null; end;
 begin
   perform name from olympus.agents;
   raise exception 'profile read allowed';
 exception when insufficient_privilege then null; end;
 begin
   perform olympus.edit('first',3,'suspend','{}');
   raise exception 'edit allowed';
 exception when insufficient_privilege then null; end;
 begin
   update olympus.agents set state='active';
   raise exception 'direct writes allowed';
 exception when insufficient_privilege then null; end;
end $$;
rollback;
