begin;
create function public.sideworld_studio_voice(
 p_character uuid, p_franchise uuid, p_actor uuid, p_action text, p_revision integer, p_draft jsonb
) returns jsonb language plpgsql security definer set search_path=pg_catalog as $$
declare
 profile jsonb;
 rev integer;
 draft jsonb;
 active jsonb;
begin
 if p_actor is null or p_action is null or p_action not in ('read','draft','approve','retire') then return null; end if;
 select voice_profile into profile from canon.characters
  where id=p_character and franchise_id=p_franchise for update;
 if not found or jsonb_typeof(profile) is distinct from 'object' then return null; end if;
 rev:=coalesce((profile->>'speechRevision')::integer,0);
 draft:=profile->'speechDraft';
 active:=profile->'speechIdentity';
 if p_action<>'read' then
  if p_revision is distinct from rev then return null; end if;
  rev:=rev+1;
  if p_action='draft' then
   if jsonb_typeof(p_draft) is distinct from 'object' or pg_column_size(p_draft)>8192
    or jsonb_typeof(p_draft->'settings') is distinct from 'object'
    or exists(select from unnest(array['locale','direction','provider','voiceId','model','referenceId','rightsEvidence']) k
      where jsonb_typeof(p_draft->k) is distinct from 'string' or btrim(p_draft->>k)='')
    or p_draft-array['locale','direction','provider','voiceId','model','referenceId','rightsEvidence','settings'] <> '{}'::jsonb
   then return null; end if;
   draft:=p_draft;
  elsif p_action='approve' then
   if draft is null or draft='null'::jsonb then return null; end if;
   active:=draft||jsonb_build_object('characterId',p_character,'schema',1,'revision',rev,
    'status','approved','approvalId',gen_random_uuid(),'approvedBy',p_actor,'approvedAt',now());
   draft:=null;
  else
   if active is null then return null; end if;
   active:=null;
  end if;
  profile:=(profile-'speechDraft'-'speechIdentity')||jsonb_build_object('speechRevision',rev);
  if draft is not null then profile:=profile||jsonb_build_object('speechDraft',draft); end if;
  if active is not null then profile:=profile||jsonb_build_object('speechIdentity',active); end if;
  update canon.characters set voice_profile=profile where id=p_character and franchise_id=p_franchise;
 end if;
 return jsonb_build_object('revision',rev,'draft',draft,'active',active);
end $$;
revoke all on function public.sideworld_studio_voice(uuid,uuid,uuid,text,integer,jsonb) from public,anon,authenticated;
grant execute on function public.sideworld_studio_voice(uuid,uuid,uuid,text,integer,jsonb) to service_role;
commit;
-- Rollback after disabling both flags: drop function public.sideworld_studio_voice(uuid,uuid,uuid,text,integer,jsonb);
