-- REVIEW / STAGING ONLY. Not an auto-applied migration.
-- Independent editorial listing; canonical quest identity and gameplay authority remain unchanged.
begin;
create table canon.quest_catalog_entries (
 draft_id uuid primary key references canon.quest_drafts(id) on delete restrict,
 slug text not null unique check (char_length(slug) between 1 and 80 and slug ~ '^[a-z0-9]+(-[a-z0-9]+)*$'
   and slug !~ '^[a-f0-9]{8}(-[a-f0-9]{4}){3}-[a-f0-9]{12}$'),
 visibility text not null check (visibility in ('hidden','coming-soon','private-preview')),
 title text not null check (char_length(title) between 1 and 120),
 premise text not null check (char_length(premise) between 1 and 500),
 duration text check (char_length(duration) between 1 and 60),
 distance text check (char_length(distance) between 1 and 60),
 difficulty text check (char_length(difficulty) between 1 and 60),
 generation bigint not null check (generation>0),
 updated_by uuid not null references auth.users(id) on delete restrict,
 updated_at timestamptz not null default now(),
 approved_by uuid references auth.users(id) on delete restrict,
 approved_at timestamptz,
 check ((visibility='hidden' and approved_by is null and approved_at is null)
     or (visibility<>'hidden' and approved_by is not null and approved_at is not null))
);
alter table canon.quest_catalog_entries enable row level security;
revoke all on canon.quest_catalog_entries from public,anon,authenticated,service_role;

-- Caller must be the trusted Studio backend, with an independently authenticated
-- actor. Explicit editor action approves exactly this public copy, not a release.
create function public.sideworld_catalog_commit_v1(
 p_actor uuid,p_draft uuid,p_slug text,p_visibility text,p_copy jsonb,p_expected_generation bigint
) returns jsonb language plpgsql security definer set search_path='' as $$
declare e canon.quest_catalog_entries; kv record; next_generation bigint;
begin
 if p_actor is null or not exists(select 1 from shared.user_roles
   where user_id=p_actor and role::text in ('OWNER','ADMIN')) then
  return jsonb_build_object('kind','unavailable');
 end if;
 if p_expected_generation is null or p_expected_generation<0 or p_expected_generation>=9223372036854775807
  or p_visibility is null or p_visibility not in ('hidden','coming-soon','private-preview')
  or p_slug is null or char_length(p_slug)>80 or p_slug !~ '^[a-z0-9]+(-[a-z0-9]+)*$'
  or p_slug ~ '^[a-f0-9]{8}(-[a-f0-9]{4}){3}-[a-f0-9]{12}$'
  or p_copy is null or jsonb_typeof(p_copy)<>'object' or pg_column_size(p_copy)>4096
 then return jsonb_build_object('kind','invalid'); end if;
 if not (p_copy ? 'title' and p_copy ? 'premise') then return jsonb_build_object('kind','invalid'); end if;
 for kv in select key,value from jsonb_each(p_copy) loop
  if kv.key not in ('title','premise','duration','distance','difficulty')
    or jsonb_typeof(kv.value)<>'string'
    or char_length(btrim(kv.value#>>'{}')) not between 1 and
       (case kv.key when 'title' then 120 when 'premise' then 500 else 60 end)
    or (kv.value#>>'{}') ~ '[[:cntrl:]<>]'
    or (kv.value#>>'{}') ~* '[a-f0-9]{8}(-[a-f0-9]{4}){3}-[a-f0-9]{12}'
  then return jsonb_build_object('kind','invalid'); end if;
 end loop;
 -- Serialize writes by the already-existing canonical quest identity.
 perform 1 from canon.quest_drafts d where d.id=p_draft for update;
 if not found then return jsonb_build_object('kind','unavailable'); end if;
 select * into e from canon.quest_catalog_entries where draft_id=p_draft;
 if coalesce(e.generation,0)<>p_expected_generation or
   (e.draft_id is not null and e.slug<>p_slug)
 then return jsonb_build_object('kind','conflict'); end if;
 if p_visibility='private-preview' and not exists(
   select 1 from canon.quest_releases r where r.source_draft_id=p_draft
    and r.visibility in ('private','private_qa') and r.document->>'contractVersion'='1'
    and r.document->>'screenModelVersion'='1')
 then return jsonb_build_object('kind','preview_unavailable'); end if;
 next_generation:=p_expected_generation+1;
 begin
  insert into canon.quest_catalog_entries(draft_id,slug,visibility,title,premise,duration,distance,difficulty,
   generation,updated_by,updated_at,approved_by,approved_at)
  values(p_draft,p_slug,p_visibility,btrim(p_copy->>'title'),btrim(p_copy->>'premise'),
   btrim(p_copy->>'duration'),btrim(p_copy->>'distance'),btrim(p_copy->>'difficulty'),
   next_generation,p_actor,now(),case when p_visibility<>'hidden' then p_actor end,
   case when p_visibility<>'hidden' then now() end)
  on conflict(draft_id) do update set visibility=excluded.visibility,title=excluded.title,
   premise=excluded.premise,duration=excluded.duration,distance=excluded.distance,difficulty=excluded.difficulty,
   generation=excluded.generation,updated_by=excluded.updated_by,updated_at=excluded.updated_at,
   approved_by=excluded.approved_by,approved_at=excluded.approved_at;
 exception when unique_violation then return jsonb_build_object('kind','conflict');
 end;
 return jsonb_build_object('kind','committed','slug',p_slug,'generation',next_generation,'status',p_visibility);
end $$;
revoke all on function public.sideworld_catalog_commit_v1(uuid,uuid,text,text,jsonb,bigint) from public,anon,authenticated;
grant execute on function public.sideworld_catalog_commit_v1(uuid,uuid,text,text,jsonb,bigint) to service_role;

-- Editor reads only its selected canonical quest's editorial record.
create function public.sideworld_catalog_editor_get_v1(p_actor uuid,p_draft uuid)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare result jsonb;
begin
 if p_actor is null or not exists(select 1 from shared.user_roles where user_id=p_actor and role::text in ('OWNER','ADMIN'))
 then return jsonb_build_object('kind','unavailable'); end if;
 if not exists(select 1 from canon.quest_drafts where id=p_draft) then return jsonb_build_object('kind','unavailable'); end if;
 select jsonb_build_object('kind','ok','slug',slug,'generation',generation,'status',visibility,
   'copy',jsonb_strip_nulls(jsonb_build_object('title',title,'premise',premise,'duration',duration,'distance',distance,'difficulty',difficulty)))
 into result from canon.quest_catalog_entries where draft_id=p_draft;
 return coalesce(result,jsonb_build_object('kind','empty','generation',0));
end $$;
revoke all on function public.sideworld_catalog_editor_get_v1(uuid,uuid) from public,anon,authenticated;
grant execute on function public.sideworld_catalog_editor_get_v1(uuid,uuid) to service_role;

-- Service-only public projection: no draft/release IDs, document, approvals,
-- private media or run data. Stable slug cursor, bounded result. No play grants.
create function public.sideworld_catalog_list_v1(p_after_slug text default null,p_limit integer default 100)
returns jsonb language sql stable security definer set search_path='' as $$
 select coalesce(jsonb_agg(row_data order by slug),'[]'::jsonb) from (
  select e.slug,jsonb_strip_nulls(jsonb_build_object('slug',e.slug,'title',e.title,'premise',e.premise,
    'status',e.visibility,'city',c.name,'franchise',f.name,'series',s.name,
    'duration',e.duration,'distance',e.distance,'difficulty',e.difficulty)) row_data
  from canon.quest_catalog_entries e join canon.quest_drafts d on d.id=e.draft_id
  join geo.cities c on c.id=d.city_id
  join canon.franchises f on f.id=d.franchise_id
  join canon.series s on s.id=d.series_id
  where e.visibility in ('coming-soon','private-preview') and e.approved_at is not null
    and (p_after_slug is null or e.slug>p_after_slug)
    and (e.visibility='coming-soon' or exists(
      select 1 from canon.quest_releases r where r.source_draft_id=d.id and r.visibility in ('private','private_qa')
      and r.document->>'contractVersion'='1' and r.document->>'screenModelVersion'='1'))
  order by e.slug limit greatest(1,least(coalesce(p_limit,100),100))
 ) q
$$;
revoke all on function public.sideworld_catalog_list_v1(text,integer) from public,anon,authenticated;
grant execute on function public.sideworld_catalog_list_v1(text,integer) to service_role;
commit;
