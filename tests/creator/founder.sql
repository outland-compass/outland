-- Stand-in for the existing Olympus founder gate in the disposable creator fixture.
create schema olympus;
create table olympus.founder(id uuid primary key);
insert into olympus.founder values(md5('1')::uuid);
create function olympus.founder_roster() returns jsonb language plpgsql as $$
begin
 if current_setting('test.founder',true) is distinct from 'yes' then raise insufficient_privilege; end if;
 return '[]';
end $$;
