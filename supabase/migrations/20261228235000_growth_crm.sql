begin;
-- One non-exposed schema. Deliberately fail if another migration took the name.
create schema growth;
revoke all on schema growth from public,anon,authenticated;
create table growth.contacts (
  id text primary key check(id ~ '^[A-Za-z0-9_-]{1,64}$'),
  city_id uuid not null references geo.cities(id),
  email text not null check(length(email) between 3 and 160 and email=lower(btrim(email))) unique,
  profile jsonb not null check(jsonb_typeof(profile)='object' and not (profile ?| array['id','email','edit'])),
  workflow jsonb check(jsonb_typeof(workflow)='object'),
  updated_at timestamptz not null default now()
);
create table growth.crm_activities (
  seq bigint generated always as identity primary key,
  contact_id text not null references growth.contacts(id),
  actor_id uuid not null references auth.users(id),
  occurred_at timestamptz not null default clock_timestamp(),
  detail text not null check(length(detail) between 1 and 1500)
);
alter table growth.contacts enable row level security;
alter table growth.crm_activities enable row level security;
revoke all on all tables in schema growth from public,anon,authenticated;
revoke all on all sequences in schema growth from public,anon,authenticated;

-- One founder workspace. Serialize only edits, using the last activity as a revision.
create function public.growth_crm_v1(payload jsonb)
returns jsonb language plpgsql security definer
set search_path = pg_catalog, pg_temp as $$
declare
  actor uuid := auth.uid();
  op text := payload->>'op';
  item jsonb := payload->'row';
  prior growth.contacts%rowtype;
  wf jsonb := nullif(item->'edit','null'::jsonb);
  place uuid;
  ver bigint;
  address text := lower(btrim(item->>'email'));
begin
  if actor is null or not exists(select 1 from olympus.founder where id=actor)
    or public.has_app_role(array['OWNER']::public.app_role[]) is not true then
    raise insufficient_privilege;
  end if;
  if op is null or op not in ('read','check','insert','update') then raise invalid_parameter_value; end if;
  if op='check' then
    return jsonb_build_object('version',coalesce((select max(seq) from growth.crm_activities),0));
  end if;
  if op<>'read' then
    -- Keep revision and append order identical under concurrent writes.
    lock table growth.contacts in share row exclusive mode;
    select coalesce(max(seq),0) into ver from growth.crm_activities;
    if (payload->>'version')::bigint is distinct from ver then
      raise exception 'stale revision' using errcode='PT409';
    end if;
    if jsonb_typeof(item) is distinct from 'object' or octet_length(item::text)>65536
      or coalesce(length(btrim(item->>'name')),0) not between 1 and 160
      or address is null or address !~ '^[^[:space:]@]+@[^[:space:]@]+[.][^[:space:]@]+$'
      or coalesce(item->>'rank','') not in ('P1','P2','P3')
      or coalesce(item->>'lang','') not in ('EN','IT') then raise invalid_parameter_value; end if;
    select * into prior from growth.contacts where id=item->>'id';
    if (op='insert' and prior.id is not null) or (op='update' and prior.id is null) then
      raise invalid_parameter_value;
    end if;
    if op='insert' then
      select id into strict place from geo.cities where slug=payload->>'city';
    else
      place:=prior.city_id;
    end if;
    -- Client-side evidence does not follow changes to identity or address.
    if op='update' and (prior.email is distinct from address
       or prior.profile->'name' is distinct from item->'name'
       or prior.profile->'phone' is distinct from item->'phone') then
      item:=item||'{"draftsStale":true}'::jsonb;
      if wf is not null then
        wf:=wf||'{"permission":"Unknown","proof":"","channel":"Unverified","next":"","date":""}'::jsonb;
      end if;
    end if;
    if prior.workflow->>'permission'='Stop' or wf->>'stage'='Declined' then
      wf:=coalesce(wf,prior.workflow)||'{"permission":"Stop"}'::jsonb;
    end if;
    if wf is not null then
      if coalesce(wf->>'stage','') not in ('Research','Qualified','Interested','Meeting','Registered','Partner','Declined')
        or coalesce(wf->>'permission','') not in ('Unknown','Recorded','Stop')
        or (wf->>'permission'='Recorded' and
          (coalesce(btrim(wf->>'proof'),'')='' or coalesce(wf->>'channel','') not in ('In person','Introduction','Email','Phone')))
        then raise invalid_parameter_value; end if;
      if wf->>'permission'='Stop' then wf:=wf||'{"next":"","date":""}'::jsonb; end if;
    end if;
    if op='insert' then
      insert into growth.contacts(id,city_id,email,profile,workflow)
      values(item->>'id',place,address,item-array['id','email','edit'],wf);
    else
      update growth.contacts set email=address,profile=item-array['id','email','edit'],workflow=wf,updated_at=now()
      where id=prior.id;
    end if;
    insert into growth.crm_activities(contact_id,actor_id,detail) values(item->>'id',actor,payload->>'detail');
    return jsonb_build_object('version',currval(pg_get_serial_sequence('growth.crm_activities','seq')));
  end if;
  -- One statement for a consistent snapshot, including its cursor.
  return (select jsonb_build_object(
    'version',coalesce((select max(seq) from growth.crm_activities),0),
    'rows',coalesce((select jsonb_agg(profile||jsonb_build_object('id',id,'email',email,'edit',workflow) order by id)
      from growth.contacts),'[]'::jsonb),
    'historyLog',coalesce((select jsonb_agg(jsonb_build_object('id',contact_id,'time',occurred_at,'text',detail) order by seq desc)
      from growth.crm_activities),'[]'::jsonb)));
end $$;
revoke all on function public.growth_crm_v1(jsonb) from public,anon,authenticated;
grant execute on function public.growth_crm_v1(jsonb) to authenticated;
commit;
