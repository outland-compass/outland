-- Synthetic disposable CI data only.
begin;
insert into auth.users(id,instance_id,aud,role,email,raw_app_meta_data,raw_user_meta_data,created_at,updated_at)
values ('da100000-0000-4000-8000-000000000001','00000000-0000-0000-0000-000000000000',
  'authenticated','authenticated','sideworld-authority-db-fixture@example.invalid',
  '{}'::jsonb,'{}'::jsonb,now(),now());

insert into universe.universes(id,slug,name,status,visibility)
values ('da200000-0000-4000-8000-000000000001','sw-authority-db-fixture','Player SQL Fixture','draft','private');

insert into canon.franchises(id,universe_id,slug,name)
values ('da300000-0000-4000-8000-000000000001',
  'da200000-0000-4000-8000-000000000001','sw-authority-db-fixture','Player SQL Fixture');

insert into canon.series(id,franchise_id,slug,name)
values ('da400000-0000-4000-8000-000000000001',
  'da300000-0000-4000-8000-000000000001','sw-authority-db-fixture','Player SQL Fixture');

insert into geo.countries(code,name) values ('ZZ','Synthetic Player QA Country')
on conflict(code) do nothing;

insert into geo.cities(id,country_code,slug,name,timezone,default_locale)
values ('da500000-0000-4000-8000-000000000001','ZZ','sw-authority-db-fixture','Synthetic Player City','UTC','en');


insert into shared.user_roles(user_id,role,created_by)
values ('da100000-0000-4000-8000-000000000001','OWNER','da100000-0000-4000-8000-000000000001');

insert into canon.quest_drafts(id,universe_id,franchise_id,series_id,city_id,created_by,request_key,input_snapshot,status,revision)
select format('da600000-0000-4000-8000-%s',lpad(n::text,12,'0'))::uuid,
 'da200000-0000-4000-8000-000000000001','da300000-0000-4000-8000-000000000001',
 'da400000-0000-4000-8000-000000000001','da500000-0000-4000-8000-000000000001',
 'da100000-0000-4000-8000-000000000001',
 format('da700000-0000-4000-8000-%s',lpad(n::text,12,'0'))::uuid,'{}'::jsonb,'draft',1
from generate_series(1,5) n;

insert into canon.quest_draft_revisions(draft_id,revision,document,diagnostics,edited_by)
select d.id,1,jsonb_build_object('contractVersion',1,'scope',jsonb_build_object(
 'universeId',d.universe_id,'franchiseId',d.franchise_id,'seriesId',d.series_id,'cityId',d.city_id))
 || case when d.id='da600000-0000-4000-8000-000000000001' then '{}'::jsonb
         else '{"screenModelVersion":1}'::jsonb end,'[]'::jsonb,d.created_by
from canon.quest_drafts d where d.created_by='da100000-0000-4000-8000-000000000001';
commit;
