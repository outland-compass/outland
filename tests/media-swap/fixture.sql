-- Disposable database only. Stand-ins for existing release and storage contracts.
do $$begin create role anon;exception when duplicate_object then null;end$$;
do $$begin create role authenticated;exception when duplicate_object then null;end$$;
do $$begin create role service_role;exception when duplicate_object then null;end$$;
create schema shared;
create schema canon;
create schema player;
create schema storage;
create table shared.user_roles(user_id uuid,role text);
create table storage.objects(bucket_id text,name text);
create table canon.quest_drafts(id uuid primary key,revision int,catalog_metadata jsonb);
create table canon.quest_releases(id uuid primary key,source_draft_id uuid,source_revision int,
  visibility text,engine_content_hash text,document jsonb);
create table canon.quest_visual_assets(id uuid primary key,draft_id uuid,revision int,brief_id text,
 source_sha256 text,storage_bucket text,storage_path text,approval_status text,mime_type text,
 rights_note text,visual_role text,approved_by uuid,approved_at timestamptz);
create table player.quest_runs(release_id uuid,engine_content_hash text,progress jsonb,sequence int,status text);
create table canon.quest_prologue_films(release_id uuid,engine_hash text,enabled boolean);
create function canon.catalog_projection_v1(uuid,int,uuid,text,text,text,uuid,jsonb) returns jsonb language sql as
$$ select jsonb_build_object('entry','{}'::jsonb,'fingerprint',engine_content_hash)
 from canon.quest_releases where id=$3 $$;
create function public.sideworld_quest_visual_review(uuid,uuid,text,text) returns boolean language plpgsql as $$
begin update canon.quest_visual_assets set approval_status=$4 where id=$2 and source_sha256=$3 and approval_status='candidate';
return found;end $$;
create function public.sideworld_private_release_editor_save_v1(uuid,uuid,text,jsonb,text) returns jsonb language plpgsql as $$
begin
 update canon.quest_releases set document=$4,engine_content_hash=$5 where id=$2 and engine_content_hash=$3;
 if not found then return '{"kind":"conflict"}';end if;
 update canon.quest_drafts set catalog_metadata=jsonb_set(catalog_metadata,'{approvedFingerprint}',to_jsonb($5))
 where catalog_metadata->>'approvedFingerprint'=$3;
 return jsonb_build_object('kind','saved','contentHash',$5,'releaseId',$2);
end $$;
