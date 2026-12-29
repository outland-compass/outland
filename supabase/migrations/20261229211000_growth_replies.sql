begin;
-- Only the digest belongs in Vault. No key in function arguments, URLs or activity text.
create function public.growth_replies_v1(payload jsonb)
returns jsonb language plpgsql security definer set search_path=pg_catalog,pg_temp as $$
declare
  token text := current_setting('request.headers',true)::jsonb->>'x-growth-monitor';
  msg text := payload->>'message';
  kind text := payload->>'kind';
  target text := payload->>'id';
  owner_id uuid;
  wf jsonb;
  notice boolean := false;
  recipients jsonb;
begin
  if token is null or token !~ '^[0-9a-f]{64}$' or not exists (
    select 1 from vault.decrypted_secrets where name='growth_monitor_sha256'
    and decrypted_secret=encode(sha256(convert_to(token,'UTF8')),'hex')
  ) then raise insufficient_privilege; end if;
  if payload->>'op'='list' then
    select coalesce(jsonb_agg(jsonb_build_object('id',id,'address',email,'subject',subject,
      'form',is_form,'time',floor(extract(epoch from sent)*1000))),'[]') into recipients from (
      select distinct on(c.id) c.id,c.email,c.profile->'EN'->>0 as subject,
        a.detail like 'Submitted via web form%' as is_form,a.occurred_at as sent
      from growth.contacts c join growth.crm_activities a on a.contact_id=c.id
      join olympus.founder f on f.id=a.actor_id
      where (a.detail like 'Sent via Gmail%' and position(c.email in lower(a.detail))>0
        or a.detail like 'Submitted via web form%' and position(split_part(c.email,'@',2) in lower(a.detail))>0)
        and coalesce(c.workflow->>'permission','') <> 'Stop'
        and coalesce(c.workflow->>'stage','') <> 'Declined'
      order by c.id,a.seq desc
    ) t;
    return recipients;
  end if;
  if payload->>'op' is distinct from 'record' or msg is null or msg !~ '^[0-9a-f]{8,32}$'
    or kind is null or kind not in ('Interested','Review','Automated','Bounce','Declined','Stop')
    then raise invalid_parameter_value; end if;
  lock table growth.contacts in share row exclusive mode;
  select a.actor_id,c.workflow into owner_id,wf
    from growth.contacts c join growth.crm_activities a on a.contact_id=c.id
    join olympus.founder f on f.id=a.actor_id
    where c.id=target and c.email=payload->>'address'
      and (a.detail like 'Sent via Gmail%' and position(c.email in lower(a.detail))>0
        or a.detail like 'Submitted via web form%' and position(split_part(c.email,'@',2) in lower(a.detail))>0)
    order by a.seq desc limit 1;
  if not found then raise insufficient_privilege; end if;
  if wf->>'permission'='Stop' or wf->>'stage'='Declined' or exists (
    select 1 from growth.crm_activities where starts_with(detail,'Gmail reply '||msg||' • ')
  ) then return jsonb_build_object('notify',false); end if;
  if kind='Interested' and wf->>'stage' in ('Research','Qualified') then
    notice := not exists(select 1 from growth.crm_activities where contact_id=target
      and detail like 'Gmail reply % • Interested');
    update growth.contacts set workflow=wf||'{"stage":"Interested"}',updated_at=now() where id=target;
  elsif kind='Stop' then
    update growth.contacts set workflow=coalesce(wf,'{}')||'{"permission":"Stop","next":"","date":""}',
      updated_at=now() where id=target;
  end if;
  insert into growth.crm_activities(contact_id,actor_id,detail)
    values(target,owner_id,'Gmail reply '||msg||' • '||kind);
  return jsonb_build_object('notify',notice);
end $$;
revoke all on function public.growth_replies_v1(jsonb) from public,authenticated,anon;
grant execute on function public.growth_replies_v1(jsonb) to anon;
commit;
