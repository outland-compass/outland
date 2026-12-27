-- Disposable blank database only. Do not run against a hosted project.
create schema auth;
create schema player;
create schema shared;
create schema canon;
do $$ begin if not exists(select from pg_roles where rolname='anon') then create role anon; end if; end $$;
do $$ begin if not exists(select from pg_roles where rolname='authenticated') then create role authenticated; end if; end $$;
do $$ begin if not exists(select from pg_roles where rolname='service_role') then create role service_role; end if; end $$;
create table auth.users(id uuid primary key,email text,email_confirmed_at timestamptz);
create table shared.user_roles(user_id uuid,role text);
create table canon.quest_drafts(id uuid primary key,catalog_metadata jsonb);
create table canon.quest_releases(id uuid primary key,source_draft_id uuid,visibility text,
 editorial_approved_at timestamptz,field_verified_at timestamptz,media_cleared_at timestamptz,published_at timestamptz);
create table player.private_access(actor_id uuid,release_id uuid,revoked_at timestamptz);
create table player.qa_access(actor_id uuid,release_id uuid,revoked_at timestamptz,expires_at timestamptz);
create table player.quest_runs(actor_id uuid,release_id uuid);
create function canon.catalog_projection_v1(uuid,integer,uuid,text,text,text,uuid,jsonb) returns jsonb
 language sql as $$ select '{"fingerprint":"sample"}'::jsonb $$;
insert into auth.users select md5(i::text)::uuid,'person'||i||'@example.invalid',case when i<5 then now() end from generate_series(1,5)i;
insert into shared.user_roles values(md5('1')::uuid,'OWNER');
insert into canon.quest_releases(id,source_draft_id,visibility) select md5('r'||i)::uuid,md5('d'||i)::uuid,'private' from generate_series(1,3)i;
insert into canon.quest_drafts select source_draft_id,jsonb_build_object('previewReleaseId',id,'slug','quest-'||row_number() over(),
'visibility','private-preview','approvedAt',now(),'approvedBy','tester','approvedFingerprint','sample') from canon.quest_releases;
create function player.can_use_release_v1(p_actor uuid,p_release uuid) returns boolean language sql as $$select false$$;
create function public.sideworld_catalog_resolve_v1(p_actor uuid,p_slug text) returns uuid language sql as $$ select null::uuid $$;
revoke all on function public.sideworld_catalog_resolve_v1(uuid,text) from public,anon,authenticated;
