-- Empty and disabled. No pilot, grant, role, release or identity is seeded.
begin;
create table player.creator_program(
 singleton boolean primary key default true check(singleton),
 enabled boolean not null default false,
 ends_at timestamptz not null,
 invite_lifetime interval not null check(invite_lifetime > interval '0')
);
create table player.creator_selection(
 slug text primary key,
 release_id uuid not null unique references canon.quest_releases(id) on delete cascade
);
create table player.creator_profiles(
 actor_id uuid primary key references auth.users(id) on delete cascade,
 profile jsonb not null,
 state text not null default 'pending' check(state in ('pending','active','declined','revoked')),
 expires_at timestamptz,
 note text not null default '',
 feedback text not null default '',
 updated_at timestamptz not null default now(),
 check(state <> 'active' or expires_at is not null)
);
create table player.creator_invites(
 id uuid primary key default gen_random_uuid(),
 token_hash bytea not null unique,
 issued_by uuid not null references auth.users(id) on delete cascade,
 expires_at timestamptz not null,
 closed_at timestamptz,
 redeemed_by uuid references auth.users(id) on delete set null
);
create table player.creator_events(
 occurred_at timestamptz not null default clock_timestamp(),
 actor_id uuid not null,
 subject_id uuid,
 action text not null,
 expires_at timestamptz
);
alter table player.creator_program enable row level security;
alter table player.creator_selection enable row level security;
alter table player.creator_profiles enable row level security;
alter table player.creator_invites enable row level security;
alter table player.creator_events enable row level security;
revoke all on player.creator_program,player.creator_selection,player.creator_profiles,
 player.creator_invites,player.creator_events from public,anon,authenticated,service_role;

-- Some clean OUTLAND installations do not have the separate consumer catalog
-- package. Never expose a substitute resolver or grant access in that case.
do $install$
begin
 if to_regprocedure('public.sideworld_catalog_resolve_v1(uuid,text)') is null then
   if exists(select from pg_attribute where attrelid='canon.quest_drafts'::regclass and attname='catalog_metadata' and not attisdropped) then
     raise exception 'Incomplete consumer catalog installation';
   end if;
   create function player.creator_catalog_release_v1(p_slug text) returns uuid
     language sql stable set search_path='' as $missing$ select null::uuid $missing$;
   revoke all on function player.creator_catalog_release_v1(text) from public,anon,authenticated,service_role;
   return;
 end if;
-- Share the original resolver's full catalog checks, without calling the access
-- predicate recursively. The helper is internal and never returns quest data.
CREATE OR REPLACE FUNCTION player.creator_catalog_release_v1(p_slug text)
 RETURNS uuid
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
 select r.id
 from canon.quest_drafts d
 join canon.quest_releases r on r.id=(d.catalog_metadata->>'previewReleaseId')::uuid
   and r.source_draft_id=d.id and r.visibility='private'
 where length(p_slug) between 1 and 80
   and p_slug ~ '^[a-z0-9]+(-[a-z0-9]+)*$'
   and d.catalog_metadata->>'slug'=p_slug
   and d.catalog_metadata->>'visibility'='private-preview'
   and d.catalog_metadata->>'approvedAt' is not null
   and d.catalog_metadata->>'approvedBy' is not null
   and canon.catalog_projection_v1(d.id,(d.catalog_metadata->>'sourceRevision')::integer,
     r.id,p_slug,'private-preview',d.catalog_metadata->>'publicTeaser',(d.catalog_metadata->>'coverAssetId')::uuid,d.catalog_metadata->'publicTrailer')->>'fingerprint'
       =d.catalog_metadata->>'approvedFingerprint'

$function$
;
revoke all on function player.creator_catalog_release_v1(text) from public,anon,authenticated,service_role;
CREATE OR REPLACE FUNCTION public.sideworld_catalog_resolve_v1(p_actor uuid, p_slug text)
 RETURNS uuid
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
 select r from player.creator_catalog_release_v1(p_slug) r
 where p_actor is not null and player.can_use_release_v1(p_actor,r)
$function$;
end $install$;

CREATE OR REPLACE FUNCTION player.can_use_release_v1(p_actor uuid, p_release uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
 select coalesce(p_actor is not null and exists(
   select 1 from canon.quest_releases r where r.id=p_release and (
    (r.visibility='published' and r.editorial_approved_at is not null
      and r.field_verified_at is not null and r.media_cleared_at is not null
      and r.published_at is not null)
    or (r.visibility='private_qa' and exists(
      select 1 from player.qa_access g where g.release_id=r.id
       and g.actor_id=p_actor and g.expires_at>now() and g.revoked_at is null))
    or (r.visibility='private' and (
      exists(select 1 from shared.user_roles u where u.user_id=p_actor
       and u.role::text in ('OWNER','ADMIN'))
      or exists(
        select 1 from player.creator_profiles c
        join player.creator_program g on g.enabled
        join player.creator_selection s on s.release_id=r.id
        where c.actor_id=p_actor and c.state='active' and c.expires_at>now()
          and player.creator_catalog_release_v1(s.slug)=r.id)
      or exists(select 1 from player.private_access a where a.release_id=r.id
       and a.actor_id=p_actor and a.revoked_at is null)
    ))
   )
 ),false);
$function$
;

-- Only the trusted Player adapter supplies p_actor from a verified session.
create function public.sideworld_creator_v1(p_actor uuid,p_request jsonb)
returns jsonb language plpgsql security definer set search_path='' as $$
declare
 op text:=p_request->>'action';
 admin_ok boolean;
 email_address text;
 prof jsonb:=p_request->'profile';
 target uuid;
 until_at timestamptz;
 campaign player.creator_program%rowtype;
 ticket uuid;
 secret text;
 row_data player.creator_profiles%rowtype;
 result jsonb:='{}';
begin
 select * into campaign from player.creator_program where enabled;
 if not found then return '{"error":"unavailable"}'; end if;
 select email into email_address from auth.users
 where id=p_actor and email_confirmed_at is not null and email is not null;
 if not found then return '{"error":"confirmation"}'; end if;
 select exists(select 1 from shared.user_roles where user_id=p_actor and role::text in ('OWNER','ADMIN')) into admin_ok;
 if op is null or jsonb_typeof(p_request)<>'object' or pg_column_size(p_request)>12288 then
   return '{"error":"invalid"}';
 end if;
 if op='apply' then
   if jsonb_typeof(prof) is distinct from 'object' then return '{"error":"invalid"}'; end if;
   if (prof - array['name','city','country','language','occupation','interests']) <> '{}'::jsonb
      or exists(select from unnest(array['name','city','country','language','occupation']) k
        where jsonb_typeof(prof->k) is distinct from 'string' or length(btrim(prof->>k)) not between 1 and 100)
      or jsonb_typeof(prof->'interests') is distinct from 'array' then return '{"error":"invalid"}'; end if;
   if jsonb_array_length(prof->'interests') not between 1 and 3
      or not (prof->'interests' <@ '["create","share","keep"]'::jsonb)
      then return '{"error":"invalid"}'; end if;
   if campaign.ends_at<=now() and not exists(select from player.creator_profiles where actor_id=p_actor)
     then return '{"error":"closed"}'; end if;
   insert into player.creator_profiles(actor_id,profile) values(p_actor,prof)
    on conflict(actor_id) do update set profile=excluded.profile,updated_at=now();
   if nullif(p_request->>'invite','') is not null then
     if not exists(select from player.creator_profiles where actor_id=p_actor and state='pending')
       then raise exception using errcode='P4101'; end if;
     update player.creator_invites set closed_at=now(),redeemed_by=p_actor
     where token_hash=sha256(convert_to(p_request->>'invite','UTF8'))
       and closed_at is null and expires_at>now() and campaign.ends_at>now()
       and issued_by<>p_actor returning id into ticket;
     if not found then raise exception using errcode='P4101'; end if;
     update player.creator_profiles set state='active',expires_at=campaign.ends_at where actor_id=p_actor;
     insert into player.creator_events(actor_id,subject_id,action,expires_at)
       values(p_actor,ticket,'redeem',campaign.ends_at);
   end if;
 elsif op='feedback' then
   if length(p_request->>'text') between 1 and 1500 then
     update player.creator_profiles set feedback=p_request->>'text',updated_at=now() where actor_id=p_actor;
   end if;
   if not found or coalesce(length(p_request->>'text'),0) not between 1 and 1500 then return '{"error":"invalid"}'; end if;
 elsif op='review' and admin_ok then null;
 elsif op<>'read' then
   if not admin_ok then return '{"error":"forbidden"}'; end if;
   if op='issue' then
     until_at:=least(campaign.ends_at,now()+campaign.invite_lifetime);
     if until_at<=now() then return '{"error":"closed"}'; end if;
     secret:=gen_random_uuid()::text;
     insert into player.creator_invites(token_hash,issued_by,expires_at)
       values(sha256(convert_to(secret,'UTF8')),p_actor,until_at) returning id into target;
     result:=jsonb_build_object('invite',secret);
   elsif op='cancel' then
     target:=(p_request->>'target')::uuid;
     update player.creator_invites set closed_at=now() where id=target and closed_at is null;
     if not found then return '{"error":"conflict"}'; end if;
   elsif op in ('approve','decline','revoke','extend','note') then
     target:=(p_request->>'target')::uuid;
     if target=p_actor then return '{"error":"forbidden"}'; end if;
     select * into row_data from player.creator_profiles where actor_id=target for update;
     if not found or row_data.updated_at is distinct from (p_request->>'version')::timestamptz
       then return '{"error":"conflict"}'; end if;
     if op='note' and length(p_request->>'text')<=1000 then
       update player.creator_profiles set note=p_request->>'text',updated_at=clock_timestamp() where actor_id=target;
     elsif op='approve' and row_data.state in ('pending','declined','revoked') and campaign.ends_at>now() then
       until_at:=campaign.ends_at;
       update player.creator_profiles set state='active',expires_at=until_at,updated_at=clock_timestamp() where actor_id=target;
     elsif (op='decline' and row_data.state='pending') or (op='revoke' and row_data.state='active') then
       update player.creator_profiles set state=case when op='decline' then 'declined' else 'revoked' end,
         updated_at=clock_timestamp() where actor_id=target;
     elsif op='extend' and row_data.state='active' then
       until_at:=(p_request->>'until')::timestamptz;
       if until_at is null or not isfinite(until_at) or until_at<=greatest(row_data.expires_at,now()) then
         return '{"error":"invalid"}'; end if;
       update player.creator_profiles set expires_at=until_at,updated_at=clock_timestamp() where actor_id=target;
     else return '{"error":"invalid"}'; end if;
   else return '{"error":"invalid"}'; end if;
   insert into player.creator_events(actor_id,subject_id,action,expires_at) values(p_actor,target,op,until_at);
 end if;
 select * into row_data from player.creator_profiles where actor_id=p_actor;
 result:=result||jsonb_build_object('email',email_address,'admin',admin_ok,'profile',row_data.profile,
   'state',case when row_data.state='active' and row_data.expires_at<=now() then 'expired' else row_data.state end,
   'until',row_data.expires_at,'end',campaign.ends_at,'feedback',row_data.feedback,
   'quests',coalesce((select jsonb_agg(s.slug order by s.slug) from player.creator_selection s
      where player.creator_catalog_release_v1(s.slug)=s.release_id and player.can_use_release_v1(p_actor,s.release_id)),'[]'));
 if admin_ok and op not in ('read','apply','feedback') then
   result:=result||jsonb_build_object('people',(select coalesce(jsonb_agg(t),'[]') from
     (select c.actor_id as id,c.profile,c.state,c.note,c.feedback,c.updated_at as version,c.expires_at as until_at,
       (select count(distinct q.release_id) from player.quest_runs q join player.creator_selection s on s.release_id=q.release_id where q.actor_id=c.actor_id) played
      from player.creator_profiles c where c.actor_id<>p_actor order by c.updated_at desc) t),
     'tickets',(select coalesce(jsonb_agg(t),'[]') from
       (select id,expires_at from player.creator_invites where closed_at is null and expires_at>now() order by expires_at desc) t));
 end if;
 return result;
exception when sqlstate 'P4101' then return '{"error":"invitation"}';
when invalid_text_representation or invalid_datetime_format or datetime_field_overflow then
 return '{"error":"invalid"}';
end $$;
revoke all on function public.sideworld_creator_v1(uuid,jsonb) from public,anon,authenticated;
grant execute on function public.sideworld_creator_v1(uuid,jsonb) to service_role;
commit;
