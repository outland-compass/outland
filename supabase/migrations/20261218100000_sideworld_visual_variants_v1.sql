-- Opt-in authoring only. Existing releases and canonical portraits remain untouched.
begin;
alter table canon.character_visual_assets add column visual_profile text
 check (visual_profile is null or (asset_role='reference_sheet' and visual_profile <> 'default'
 and length(visual_profile)<=40 and visual_profile ~ '^[a-z][a-z0-9]*(-[a-z0-9]+)*$'));
create unique index character_variant_version on canon.character_visual_assets
 (character_id,visual_profile,visual_version) where visual_profile is not null;

create table canon.quest_visual_profiles (
 draft_id uuid references canon.quest_drafts(id), revision integer check(revision>0),
 profile text not null, pins jsonb not null check(jsonb_typeof(pins)='array' and jsonb_array_length(pins) between 1 and 128),
 created_by uuid not null, created_at timestamptz not null default now(),
 primary key(draft_id,revision)
);
alter table canon.quest_visual_profiles enable row level security;
revoke all on canon.quest_visual_profiles from public, anon, authenticated;

create function public.sideworld_variant_register(p_character uuid,p_profile text,p_version integer,
 p_path text,p_sha text,p_actor uuid,p_rights text,p_universe text,p_franchise text)
returns uuid language plpgsql security definer set search_path='' as $$
declare result uuid;
begin
 if p_profile is null or p_actor is null or nullif(trim(p_rights),'') is null
 or p_path not in (p_character||'/v'||p_version||'/'||p_sha||'.png',
 p_character||'/v'||p_version||'/'||p_sha||'.webp',p_character||'/v'||p_version||'/'||p_sha||'.jpg')
 or not exists(select from storage.objects where bucket_id='sideworld-character-media' and name=p_path)
 or not exists(select from canon.characters c join canon.franchises f on f.id=c.franchise_id
 join universe.universes u on u.id=f.universe_id where c.id=p_character and c.canon_status='approved'
 and f.slug=p_franchise and u.slug=p_universe)
 then raise exception 'Invalid visual variant'; end if;
 insert into canon.character_visual_assets(character_id,visual_profile,visual_version,asset_role,storage_bucket,
 storage_path,source_sha256,source_document,rights_note,approval_status,approved_by,approved_at)
 values(p_character,p_profile,p_version,'reference_sheet','sideworld-character-media',p_path,p_sha,
 'Visual variant / '||p_profile,p_rights,'approved',p_actor,now()) returning id into result;
 return result;
end $$;

-- Explicit, one-time selection on an unreleased draft. Require an exact cast.
create function public.sideworld_variant_pin(p_draft uuid,p_revision integer,p_profile text,p_actor uuid,
 p_universe text,p_franchise text,p_assets uuid[]) returns jsonb
language plpgsql security definer set search_path='' as $$
declare d canon.quest_drafts; pins jsonb;
begin
 select q.* into strict d from canon.quest_drafts q join canon.franchises f on f.id=q.franchise_id
 join universe.universes u on u.id=f.universe_id
 where q.id=p_draft and q.revision=p_revision and q.created_by=p_actor and q.status='draft'
 and f.slug=p_franchise and u.slug=p_universe for update of q;
 if exists(select from canon.quest_releases where source_draft_id=p_draft and source_revision=p_revision)
 then raise exception 'Already released'; end if;
 select jsonb_agg(jsonb_build_object('characterId',a.character_id,'assetId',a.id,
 'visualVersion',a.visual_version,'sha256',a.source_sha256) order by a.character_id)
 into pins from canon.character_visual_assets a join canon.characters c on c.id=a.character_id
 where a.id=any(p_assets) and a.visual_profile=p_profile and c.franchise_id=d.franchise_id
 and c.canon_status='approved' and a.approval_status='approved' and nullif(trim(a.rights_note),'') is not null;
 if pins is null or jsonb_array_length(pins)<>cardinality(p_assets)
 or (select count(distinct x->>'characterId') from jsonb_array_elements(pins) x)<>cardinality(p_assets)
 then raise exception 'Invalid or ambiguous cast'; end if;
 insert into canon.quest_visual_profiles(draft_id,revision,profile,pins,created_by)
 values(p_draft,p_revision,p_profile,pins,p_actor);
 return pins;
end $$;

create function public.sideworld_visual_context(p_draft uuid default null,p_revision integer default null,
 p_release uuid default null) returns jsonb language plpgsql stable security definer set search_path='' as $$
declare v canon.quest_visual_profiles;
begin
 if p_release is not null then
 select source_draft_id,source_revision into strict p_draft,p_revision from canon.quest_releases where id=p_release;
 end if;
 if p_draft is null or p_revision is null then raise exception 'Missing scope'; end if;
 select * into v from canon.quest_visual_profiles where draft_id=p_draft and revision=p_revision;
 if not found then return '{"visualProfile":"default","pins":[]}'::jsonb; end if;
 if exists(select from jsonb_array_elements(v.pins) x where not exists(
 select from canon.character_visual_assets a where a.id=(x->>'assetId')::uuid
 and a.character_id=(x->>'characterId')::uuid and a.visual_profile=v.profile
 and a.source_sha256=x->>'sha256' and a.visual_version=(x->>'visualVersion')::integer
 and a.approval_status='approved' and nullif(trim(a.rights_note),'') is not null))
 then raise exception 'Unavailable variant'; end if;
 return jsonb_build_object('visualProfile',v.profile,'pins',v.pins);
end $$;
revoke all on function public.sideworld_visual_context(uuid,integer,uuid) from public,anon,authenticated;
grant execute on function public.sideworld_visual_context(uuid,integer,uuid) to service_role;
revoke all on function public.sideworld_variant_pin(uuid,integer,text,uuid,text,text,uuid[]) from public,anon,authenticated;
grant execute on function public.sideworld_variant_pin(uuid,integer,text,uuid,text,text,uuid[]) to service_role;
revoke all on function public.sideworld_variant_register(uuid,text,integer,text,text,uuid,text,text,text) from public,anon,authenticated;
grant execute on function public.sideworld_variant_register(uuid,text,integer,text,text,uuid,text,text,text) to service_role;
commit;
