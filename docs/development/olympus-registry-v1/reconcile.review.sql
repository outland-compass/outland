select count(*) as agents,count(instructions) as profiles,count(*) filter(where state='active') as active,count(*) filter(where pilot) as pilot, count(*) filter(where approval='approved') as approved from olympus.agents;
select count(*) as differences from olympus.imports i cross join lateral jsonb_array_elements(snapshot->'agents') x left join olympus.agents a on a.id=x->>'id' where (a.name,a.team,a.job,a.mandate,coalesce(a.supervisor,'darko'),a.approval,a.state,a.pilot) is distinct from (x->>'name',x->>'sector',x->>'role',x->>'mandate',x->>'reports_to',x->>'approval',x->>'runtime_status',(x->>'pilot_adapter')::boolean);
do $$
begin
 if (select count(*) from olympus.agents) <> 35 or
 (select count(*) from olympus.agents where approval='approved' and instructions is not null)<>26 or
 (select count(*) from olympus.agents where pilot)<>8 or
 exists(select 1 from olympus.agents where state<>'not_activated') or
 exists(select 1 from olympus.permissions) then raise exception 'bootstrap parity'; end if;
end $$;
