do $$
declare
 actor uuid:=gen_random_uuid(); draft uuid:=gen_random_uuid(); rid uuid:=gen_random_uuid();
 old_id uuid:=gen_random_uuid(); new_id uuid:=gen_random_uuid(); doc jsonb; change jsonb;
 a text:=repeat('a',64); b text:=repeat('b',64);
begin
 if has_function_privilege('authenticated','public.sideworld_private_media_swap_v1(uuid,uuid,text,text,jsonb,boolean)','execute')
 or has_function_privilege('anon','public.sideworld_private_media_swap_v1(uuid,uuid,text,text,jsonb,boolean)','execute')
 then raise exception 'Unexpected execution grant';end if;
 insert into shared.user_roles values(actor,'OWNER');
 insert into canon.quest_drafts values(draft,2,jsonb_build_object('visibility','private-preview',
    'previewReleaseId',rid,'approvedFingerprint',a));
 doc:=replace(replace('{"scenes":[{"screens":[{"kind":"story","media":[{"assetId":"OLD","sourceSha256":"SHA","sourceRevision":1,
    "role":"primary","presentation":"single","editorialReferences":[{"assetId":"OLD","briefId":"intro"}]}]}]}]}',
    'OLD',old_id::text),'SHA',a)::jsonb;
 insert into canon.quest_releases values(rid,draft,2,'private',a,doc);
 insert into player.quest_runs values(rid,a,'{"answer":1}',17,'active'),(rid,'stale','{}',12,'paused');
 insert into canon.quest_prologue_films values(rid,a,true);
 insert into storage.objects values('bucket','old'),('bucket','new');
 insert into canon.quest_visual_assets values
   (old_id,draft,1,'intro',a,'bucket','old','approved','image/webp','internal','sketchbook'),
   (new_id,draft,2,'intro',b,'bucket','new','candidate','image/webp','internal','sketchbook');
 change:=jsonb_build_object('scene',0,'screen',0,'media',0,'old',old_id,'asset',new_id,'revision',2,'brief','intro','sha',b);
 begin
   perform public.sideworld_private_media_swap_v1(actor,rid,a,b,jsonb_build_array(change,change),false);
   raise exception 'Duplicate unexpectedly accepted';
 exception when others then if sqlerrm<>'Media target changed' then raise;end if;end;
 if (select approval_status from canon.quest_visual_assets where id=new_id)<>'candidate' then raise exception 'Partial approval';end if;
 perform public.sideworld_private_media_swap_v1(actor,rid,a,b,jsonb_build_array(change),false);
 if not exists(select from player.quest_runs where sequence=17 and status='active' and progress='{"answer":1}' and engine_content_hash=b)
 or not exists(select from player.quest_runs where engine_content_hash='stale' and sequence=12)
 or not exists(select from canon.quest_prologue_films where enabled and engine_hash=b)
 or not exists(select from canon.quest_drafts where catalog_metadata->>'approvedFingerprint'=b)
 then raise exception 'Continuity failure';end if;
 begin
   perform public.sideworld_private_media_swap_v1(actor,rid,a,b,jsonb_build_array(change),false);
   raise exception 'Stale hash accepted';
 exception when no_data_found then null;end;
 perform public.sideworld_private_media_swap_v1(actor,rid,b,a,jsonb_build_array(change||
   jsonb_build_object('asset',old_id,'revision',1,'old',new_id,'sha',a)),true);
 if not exists(select from canon.quest_releases where document=doc and engine_content_hash=a)
 then raise exception 'Incorrect undo';end if;
end $$;
