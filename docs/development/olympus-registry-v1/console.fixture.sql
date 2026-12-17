-- Isolated test database only.
create role anon nologin;
create role authenticated nologin;
create role service_role nologin;
create schema shared;
create schema auth;
create schema supabase_migrations;
create table supabase_migrations.schema_migrations(version text,name text);
insert into supabase_migrations.schema_migrations values ('20261217143907','olympus_private_registry_staging_v1');
create type public.app_role as enum('OWNER','ADMIN');
create table shared.user_roles(user_id uuid,role public.app_role);
insert into shared.user_roles values('00000000-0000-4000-a000-000000000001','OWNER');
create function auth.uid() returns uuid language sql stable as $$ select nullif(current_setting('request.jwt.claim.sub',true),'')::uuid $$;
create function public.has_app_role(allowed public.app_role[]) returns boolean language sql stable security definer set search_path='' as $$
 select exists(select from shared.user_roles where user_id=auth.uid() and role=any(allowed)) $$;
insert into olympus.teams values('qa','QA');
select olympus.create_draft('sample'||i,'Example','qa','Tester','Test',null) from generate_series(1,35) i;
