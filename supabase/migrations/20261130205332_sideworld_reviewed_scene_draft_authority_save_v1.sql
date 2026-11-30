-- Production-assigned migration ledger version 20261130205332.
-- Exact reviewed SQL statements applied after founder approval and transactional no-op/rollback verification.
-- Source: sideworld_studio PR #512, commit 4575d5c04108dd6881f8f75639fead50e47b5fef.
-- No tables, quest content, existing RPCs or release eligibility changed.

create function public.sideworld_scene_release_authority_v1(p_actor uuid,p_draft uuid)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare r canon.quest_releases;
begin
 if p_actor is null or not exists(select 1 from shared.user_roles
  where user_id=p_actor and role::text in ('OWNER','ADMIN')) then
  return jsonb_build_object('kind','unavailable');
 end if;
 select * into r from canon.quest_releases
 where source_draft_id=p_draft and document->>'screenModelVersion'='1'
 order by source_revision desc limit 1;
 if not found then return jsonb_build_object('kind','draft'); end if;
 return jsonb_build_object('kind','release','releaseId',r.id,'draftId',r.source_draft_id,
 'revision',r.source_revision,'visibility',r.visibility,'contentHash',r.engine_content_hash,'document',r.document);
end $$;
revoke all on function public.sideworld_scene_release_authority_v1(uuid,uuid) from public,anon,authenticated;
grant execute on function public.sideworld_scene_release_authority_v1(uuid,uuid) to service_role;

create function public.sideworld_reviewed_scene_draft_save_v1(
 p_actor uuid,p_draft uuid,p_expected_revision integer,p_expected_document jsonb,p_document jsonb)
returns integer language plpgsql security definer set search_path='' as $$
declare d canon.quest_drafts; old canon.quest_draft_revisions;
begin
 if p_actor is null or not exists(select 1 from shared.user_roles
  where user_id=p_actor and role::text in ('OWNER','ADMIN')) then
  raise exception 'Admin required' using errcode='42501';
 end if;
 select * into d from canon.quest_drafts where id=p_draft for update;
 if not found or d.status<>'draft' or d.model is distinct from 'reviewed-scene-screens-v1'
    or p_expected_revision is null or p_expected_revision<1 or d.revision<>p_expected_revision
 then raise exception 'Current reviewed draft unavailable'; end if;
 select * into old from canon.quest_draft_revisions where draft_id=p_draft and revision=d.revision;
 if not found or old.document is distinct from p_expected_document
    or old.document->>'screenModelVersion' is distinct from '1'
    or jsonb_typeof(old.diagnostics) is distinct from 'array'
 then raise exception 'Draft changed or invalid'; end if;
 -- All historical revisions must have remained release-blocked.
 -- Both installed release-create RPCs reject error diagnostics; the legacy
 -- exact R17 exception requires a legacy document, not Scene Screens.
 -- No prior eligible release can race this narrow authoring transition.
 if exists(select 1 from canon.quest_releases where source_draft_id=p_draft)
    or exists(select 1 from canon.quest_draft_revisions r where r.draft_id=p_draft and
       (r.document->>'screenModelVersion' is distinct from '1'
        or jsonb_typeof(r.diagnostics) is distinct from 'array'
        or not exists(select 1 from jsonb_array_elements(
          case when jsonb_typeof(r.diagnostics)='array' then r.diagnostics else '[]'::jsonb end) e
          where e->>'severity'='error')))
 then raise exception 'Release authority or historical eligibility prevents draft save'; end if;
 if jsonb_typeof(p_document) is distinct from 'object'
    or pg_column_size(p_document)>250000
    or (p_document-'scenes') is distinct from (old.document-'scenes')
 then raise exception 'Protected authoring content changed'; end if;
 if p_document=old.document then return d.revision; end if;
 -- Existing save performs scope validation and compare-and-swap under the
 -- same row lock. Diagnostic array comes from DB, never caller-supplied.
 return public.sideworld_quest_draft_save(p_draft,p_actor,d.revision,p_document,old.diagnostics,d.model,'{}'::jsonb);
end $$;
revoke all on function public.sideworld_reviewed_scene_draft_save_v1(uuid,uuid,integer,jsonb,jsonb) from public,anon,authenticated;
grant execute on function public.sideworld_reviewed_scene_draft_save_v1(uuid,uuid,integer,jsonb,jsonb) to service_role;
