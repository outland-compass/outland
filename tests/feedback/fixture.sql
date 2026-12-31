-- Disposable empty test DB only. CI cluster already supplies Supabase roles.
create schema auth;
create schema canon;
create schema player;
create table auth.users(id uuid primary key);
create table canon.quest_drafts(id uuid primary key);
create table canon.quest_releases(id uuid primary key,source_draft_id uuid,source_revision int);
create table player.quest_runs(id uuid primary key, actor uuid, release uuid, sequence int, status text, visibility text);
create function public.sideworld_player_run_get_v1(uuid,uuid) returns jsonb language sql as $$
 select jsonb_build_object('actorId',actor,'versionId',release,'sequence',sequence,'status',status,'accessMode',visibility)
 from player.quest_runs where actor=$1 and id=$2
$$;
