-- Keep opaque visual brief IDs case-sensitive across reservation and completion.
-- Both changes succeed or roll back together. Fail quickly on busy tables.
do $migration$
begin
  perform set_config('lock_timeout', '3s', true);
  alter table canon.quest_visual_jobs
    drop constraint quest_visual_jobs_brief_id_check,
    add constraint quest_visual_jobs_brief_id_check
      check (length(brief_id) between 1 and 128 and brief_id ~ '^[A-Za-z0-9._-]+$');
  alter table canon.quest_visual_assets
    drop constraint quest_visual_assets_brief_id_check,
    add constraint quest_visual_assets_brief_id_check
      check (length(brief_id) between 1 and 128 and brief_id ~ '^[A-Za-z0-9._-]+$');
end
$migration$;
