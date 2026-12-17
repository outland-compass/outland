-- Run only on a disposable empty installation. All fixtures are discarded.
begin;
set local search_path = olympus,pg_catalog;
do $$
declare k integer;
begin
 if exists(select 1 from agents) then raise exception 'expected empty rehearsal'; end if;
 insert into teams values('sample','Sample');
 for k in 1..500 loop
  perform create_draft('a'||k,'Test','sample','Example','Synthetic',null);
  if k in (1,35,500) and (select count(*) from agents)<>k then raise exception 'count'; end if;
 end loop;
 begin
  perform edit('a1',1,'draft','{"authority":"all"}');
  raise exception 'authority injection';
 exception when check_violation then null; end;
 begin
  perform edit('a1',1,'publish','{"version":1}');
  raise exception 'proposed published';
 exception when raise_exception then
  if sqlerrm<>'approval required' then raise; end if;
 end;
 update agents set approval='approved',published=1,state='active' where id='a1';
 insert into permissions values('a1',repeat('a',64),'read','test/test','',1);
 perform edit('a1',1,'draft','{"voice":{"pace":1}}');
 perform edit('a1',2,'publish','{"version":2}');
 if (select profile from versions where agent='a1' and version=3) is distinct from '{"voice":{"pace":1}}'::jsonb then raise exception 'publish'; end if;
 begin
  perform edit('a1',2,'suspend','{}');
  raise exception 'stale accepted';
 exception when raise_exception then
  if sqlerrm<>'conflict' then raise; end if;
 end;
 perform edit('a1',3,'publish','{"version":1}');
 if (select profile from versions where agent='a1' and version=4)<>'{}' then raise exception 'restore'; end if;
 if decision('a1',repeat('a',64),'read','test/test','') is distinct from 1 or
    decision('a1',repeat('a',64),'read','wrong','') is not null or
    decision('a1',repeat('b',64),'read','test/test','') is not null or
    decision('a2',repeat('a',64),'read','test/test','') is not null then raise exception 'binding'; end if;
 perform edit('a1',4,'suspend','{}');
 if decision('a1',repeat('a',64),'read','test/test','') is not null then raise exception 'revocation'; end if;
 begin
  update agents set supervisor='a2' where id='a1';
  update agents set supervisor='a1' where id='a2';
  set constraints all immediate;
  raise exception 'cycle accepted';
 exception when raise_exception then
  if sqlerrm<>'reporting cycle' then raise; end if;
 end;
end $$;
rollback;
