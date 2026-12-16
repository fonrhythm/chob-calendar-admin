begin;
do $guard$ begin if (select md5(prosrc) from pg_proc where oid='public.chob_public_feed()'::regprocedure)<>'84d54e9fb57a269a0a902cdaa50bae81' then raise exception '公共feed定义已变化，请重新核对';end if;end $guard$;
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
 /* company-attendance-v1: company label is presentation only; no personal attendance identifiers. */
 SELECT coalesce(jsonb_agg(r||CASE WHEN nullif(btrim(e.attributes->'company_activity'->>'company'),'') IS NOT NULL AND e.attributes->'company_activity'->>'attendance'='unannounced' AND coalesce(cardinality(e.artist_ids),0)=0 THEN jsonb_build_object('name',btrim(e.attributes->'company_activity'->>'company')||'艺人','artist_names',jsonb_build_array(btrim(e.attributes->'company_activity'->>'company')||'艺人'),'artist_count',1) ELSE '{}'::jsonb END),'[]'::jsonb) INTO rows FROM jsonb_array_elements(rows) r LEFT JOIN public.events e ON e.id::text=CASE WHEN r->>'kind'='task' THEN r->>'event_id' ELSE r->>'id' END;
 RETURN chob_private.with_drama_cast_display(jsonb_set(base,'{records}',rows));
END $function$
;
update chob_cache.versions set revision=revision+1 where kind='feed';
notify pgrst,'reload schema';
commit;
