-- Synthetic fixture only. Source suspension and offline replay use the same expected revision.
begin;
select olympus.edit('first',3,'suspend','{}');
do $$
begin
 if exists(select from olympus.permissions)
    or (select count(*) from olympus.agents where state='suspended' and policy_epoch=2)<>2
    or (select count(*) from olympus.events)<>6 then
   raise exception 'incomplete suspension';
 end if;
 begin
   perform olympus.edit('first',3,'suspend','{}');
   raise exception 'stale replay accepted';
 exception when raise_exception then
   if sqlerrm <> 'conflict' then raise; end if;
 end;
end $$;
set local role olympus_decision_service;
do $$
begin
 if olympus.decision('first',repeat('b',64),'read','test/fixture','') is not null then
   raise exception 'grant survived replay';
 end if;
end $$;
commit;
