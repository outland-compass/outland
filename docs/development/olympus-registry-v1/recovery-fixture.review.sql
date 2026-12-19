-- Synthetic fixtures only. Exercise a live grant and a revoked grant across pg_restore.
insert into olympus.teams values('fixture','Fixture');
select olympus.create_draft('first','First','fixture','Review','Synthetic',null);
select olympus.create_draft('second','Second','fixture','Review','Synthetic','first');
update olympus.agents set approval='approved',published=1,state='active';
insert into olympus.permissions select id,repeat('b',64),'read','test/fixture','',1 from olympus.agents;
select olympus.edit('second',1,'suspend','{}');
select olympus.edit('first',1,'draft','{"voice":"sample"}');
select olympus.edit('first',2,'publish','{"version":2}');
