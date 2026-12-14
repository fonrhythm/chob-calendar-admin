CREATE OR REPLACE FUNCTION public.chob_public_feed()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$ DECLARE base jsonb; rows jsonb; BEGIN
 base:=public.chob_public_feed_legacy034();
 SELECT coalesce(jsonb_agg(r.value || /* chob-task-completion-feed-v1 */ CASE WHEN r.value->>'kind'='task' THEN
 coalesce((SELECT chob_private.task_completion_state(t,e) FROM public.tasks t
 WHERE t.id=nullif(r.value->>'id','')::uuid AND t.event_id=e.id),'{}'::jsonb)
 ELSE '{}'::jsonb END || jsonb_build_object(
 /* chob-rich-text-details-v1 */ 'rich_text',CASE WHEN r.value->>'kind'='event' THEN e.attributes->'rich_text' ELSE NULL END,'spectator_status',CASE WHEN e.attributes->>'spectator_status' IN ('allowed','not_allowed') THEN e.attributes->>'spectator_status' ELSE 'unknown' END,'field_states', /* spectator-status-v1 */ coalesce(e.field_states,'{}'::jsonb)||jsonb_build_object('spectator_status',CASE WHEN e.attributes->>'spectator_status' IN ('allowed','not_allowed') THEN e.attributes->>'spectator_status' ELSE 'unknown' END),'venue_entity',(SELECT jsonb_build_object('id',v.id,'name',v.name,'city',v.city) FROM public.venues v WHERE v.id=e.venue_id),
 'parent_event',(SELECT jsonb_build_object('id',p.id,'title',p.title) FROM public.events p WHERE p.id=e.parent_event_id AND EXISTS(SELECT 1 FROM jsonb_array_elements(base->'records') q WHERE q->>'id'=p.id::text AND q->>'kind'='event')),
 'sources',coalesce((SELECT jsonb_agg(jsonb_build_object('id',s.id,'url',s.url,'platform',s.platform,'account',s.account,'priority',s.priority,'verification',s.verification,'verified_at',s.verified_at,'role',x.role,'is_primary',x.is_primary) ORDER BY x.is_primary DESC,s.priority,s.created_at) FROM public.event_sources x JOIN public.sources s ON s.id=x.source_id WHERE x.event_id=e.id),'[]'),
 'last_verified_at',(SELECT max(s.verified_at) FROM public.event_sources x JOIN public.sources s ON s.id=x.source_id WHERE x.event_id=e.id AND s.verification='verified'),
 'changes',coalesce((SELECT jsonb_agg(jsonb_build_object('field',h.field,'old_value',h.old_value,'new_value',h.new_value,'changed_at',h.changed_at,'source_id',h.source_id) ORDER BY h.changed_at DESC) FROM (SELECT * FROM public.event_changes h WHERE h.event_id=e.id AND h.old_value IS NOT NULL AND h.field NOT IN ('admin_deleted_at','status') ORDER BY h.changed_at DESC LIMIT 30) h),'[]'),
 'companies',coalesce((SELECT jsonb_agg(jsonb_build_object('id',c.id,'name',c.name,'role',x.role,'source_id',x.source_id)) FROM public.event_companies x JOIN public.companies c ON c.id=x.company_id JOIN public.sources s ON s.id=x.source_id WHERE x.event_id=e.id AND s.verification='verified' AND s.priority<=4),'[]')
 )), '[]') INTO rows FROM jsonb_array_elements(base->'records') r(value)
 LEFT JOIN public.events e ON e.id=nullif(CASE WHEN r.value->>'kind'='task' THEN r.value->>'event_id' ELSE r.value->>'id' END,'')::uuid;
 RETURN chob_private.with_drama_cast_display(jsonb_set(base,'{records}',rows));
END $function$
;
CREATE OR REPLACE FUNCTION public.chob_drama_public_feed()
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
 select case when exists(select 1 from public.drama_release where singleton and enabled) then
 jsonb_build_object(
 'dramas',coalesce((select jsonb_agg(jsonb_build_object('id',s.id,'titleZh',s.data->'titleZh','titleEn',s.data->'titleEn','titleTh',s.data->'titleTh','types',s.data->'types','production',s.data->'production','productionCompany',s.data->'productionCompany','poster',s.data->'poster','images',s.data->'images','synopsis',s.data->'synopsis','source',s.data->'source','cast',coalesce(s.data->'cast','[]'::jsonb),'rules',coalesce(s.data->'rules','[]'::jsonb))) from public.drama_series s where state='ready'),'[]'::jsonb),
 'platforms',coalesce((select jsonb_agg(jsonb_build_object('id',p.id,'name',p.name,'logo',p.logo)) from public.drama_platforms p),'[]'::jsonb),
 'changes',coalesce((select jsonb_agg(n.change) from public.drama_notices n join public.drama_series s on s.id=n.series_id where s.state='ready'),'[]'::jsonb),
 'events',coalesce((select jsonb_agg(jsonb_build_object('id',l.id,'dramaId',l.series_id,'eventId',l.event_id,'name',e.title,'date',e.date)) from public.drama_event_links l join public.drama_series s on s.id=l.series_id join public.events e on e.id=l.event_id where s.state='ready' and e.status='published' and e.attributes->>'admin_deleted_at' is null and (e.scheduled_publish_at is null or e.scheduled_publish_at<=now())),'[]'::jsonb),'artists','[]'::jsonb)
 else jsonb_build_object('dramas','[]'::jsonb,'platforms','[]'::jsonb,'changes','[]'::jsonb,'events','[]'::jsonb,'artists','[]'::jsonb) end;
$function$
;