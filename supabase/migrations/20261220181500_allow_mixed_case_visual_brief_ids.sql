-- Preserve exact case for authored brief IDs throughout reservation and ingest.
-- Reverting to lowercase-only checks requires zero uppercase rows in both tables.
begin;
set local lock_timeout = '2s';

alter table canon.quest_visual_jobs
  drop constraint quest_visual_jobs_brief_id_check,
  add constraint quest_visual_jobs_brief_id_check
    check (length(brief_id) between 1 and 128 and brief_id ~ '^[A-Za-z0-9._-]+$');

alter table canon.quest_visual_assets
  drop constraint quest_visual_assets_brief_id_check,
  add constraint quest_visual_assets_brief_id_check
    check (length(brief_id) between 1 and 128 and brief_id ~ '^[A-Za-z0-9._-]+$');

commit;
