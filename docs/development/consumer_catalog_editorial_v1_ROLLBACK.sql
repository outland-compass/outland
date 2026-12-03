-- REVIEW ONLY: never run against production without specific authorization.
-- First disable catalog publishing and consumption. Preserve all approved
-- metadata after first use; physical rollback is ONLY valid before activation.
begin;
set local lock_timeout='5s';
lock table canon.quest_drafts in access exclusive mode;
do $catalog_rollback$
begin
 if exists(select 1 from canon.quest_drafts where catalog_metadata <> '{}'::jsonb)
 then raise exception 'Catalog metadata exists; disable flags and preserve it'; end if;
end
$catalog_rollback$;
drop function public.sideworld_catalog_cover_v1(text);
drop function public.sideworld_catalog_cover_candidates_v1(uuid,uuid);
drop function public.sideworld_catalog_resolve_v1(uuid,text);
drop function public.sideworld_catalog_list_v1(text,integer);
drop function public.sideworld_catalog_commit_v1(uuid,uuid,integer,uuid,text,text,text,bigint,text,uuid,jsonb);
drop function public.sideworld_catalog_preview_v1(uuid,uuid,integer,uuid,text,text,text,uuid,jsonb);
drop function canon.catalog_projection_v1(uuid,integer,uuid,text,text,text,uuid,jsonb);
drop index canon.quest_drafts_catalog_slug_v1;
alter table canon.quest_drafts drop column catalog_metadata;
commit;
