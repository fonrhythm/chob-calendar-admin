begin;
DO $guard$ BEGIN IF (SELECT md5(prosrc) FROM pg_proc WHERE oid='public.chob_save_event_architecture(jsonb,jsonb,text,jsonb,jsonb)'::regprocedure)<>'50d91ed1f63be41cf162c8ac2d6e122a' THEN RAISE EXCEPTION 'Company activity dependency changed: chob_save_event_architecture'; END IF; END $guard$;
CREATE OR REPLACE FUNCTION public.chob_save_event_architecture(payload jsonb, task_payload jsonb, expected_updated_at text DEFAULT NULL::text, notice_payload jsonb DEFAULT NULL::jsonb, provenance jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE result jsonb; sid uuid; entry jsonb; eid uuid:=(payload->>'id')::uuid; previous text:=current_setting('chob.change_source',true);
BEGIN
 PERFORM chob_private.require_provenance_editor();
 /* company-all-attendance-v2: select current company roster, not an unknown-field declaration. */
 IF nullif(btrim(payload->'attributes'->'company_activity'->>'company'),'') IS NOT NULL THEN
  IF length(btrim(payload->'attributes'->'company_activity'->>'company'))>150 THEN RAISE EXCEPTION '公司名称最多150字'; END IF;
  payload:=jsonb_set(payload,'{company}',to_jsonb(btrim(payload->'attributes'->'company_activity'->>'company')));
  payload:=jsonb_set(payload,'{artist_ids}',coalesce((SELECT jsonb_agg(a.id ORDER BY a.id) FROM public.artists a WHERE a.deleted_at IS NULL AND lower(regexp_replace(btrim(a.company),'\s+',' ','g'))=lower(regexp_replace(payload->>'company','\s+',' ','g'))),'[]'::jsonb));
  payload:=jsonb_set(payload,'{attributes}',coalesce(payload->'attributes','{}'::jsonb)||jsonb_build_object(
   'company_activity',jsonb_build_object('company',payload->>'company','attendance','all'),
   'unmatched_artist',(payload->>'company')||'艺人','unmatched_import_names','[]'::jsonb,'artist_selections',payload->'artist_ids','cp_ids','[]'::jsonb,'drama_cast',null,
   'field_states',coalesce(payload->'attributes'->'field_states','{}'::jsonb)||'{"artist_ids":"known"}'::jsonb));
 END IF;

 payload:=jsonb_set(payload,'{attributes,field_states}',coalesce((SELECT jsonb_object_agg(key,value) FROM jsonb_each(coalesce(payload->'attributes'->'field_states','{}')) WHERE value<>'""'::jsonb),'{}'));
 IF payload->>'status'='published' AND EXISTS(SELECT 1 FROM public.entity_reviews r WHERE r.event_id=eid AND r.status='pending') THEN RAISE EXCEPTION '请先处理关联的实体匹配异常'; END IF;
 IF provenance ? 'new_source' THEN sid:=public.chob_add_source(provenance->'new_source');
 ELSE sid:=nullif(provenance->>'source_id','')::uuid; END IF;
 IF sid IS NOT NULL AND NOT EXISTS(SELECT 1 FROM public.sources WHERE id=sid) THEN RAISE EXCEPTION '来源不存在'; END IF;
 IF EXISTS(SELECT 1 FROM jsonb_each_text(coalesce(payload->'attributes'->'field_states','{}')) WHERE value='tba') AND sid IS NULL THEN
 RAISE EXCEPTION '官方尚未公布需关联公告证据'; END IF;
 PERFORM set_config('chob.change_source',coalesce(sid::text,''),true);
 IF notice_payload IS NOT NULL THEN result:=public.chob_save_event_with_notice(payload,task_payload,expected_updated_at,notice_payload);
 ELSE result:=public.chob_save_event_bundle_v2(payload,task_payload,expected_updated_at); END IF;
 IF sid IS NOT NULL THEN
 IF coalesce((provenance->>'is_primary')::boolean,false) THEN UPDATE public.event_sources SET is_primary=false WHERE event_id=eid; END IF;
 INSERT INTO public.event_sources(event_id,source_id,role,is_primary) VALUES(eid,sid,coalesce(provenance->>'role','announcement'),coalesce((provenance->>'is_primary')::boolean,false))
 ON CONFLICT(event_id,source_id) DO UPDATE SET role=excluded.role,is_primary=excluded.is_primary;
 END IF;
 IF provenance ? 'companies' THEN
 FOR entry IN SELECT value FROM jsonb_array_elements(provenance->'companies') LOOP
 INSERT INTO public.event_companies(event_id,company_id,role,source_id) VALUES(eid,(entry->>'company_id')::uuid,entry->>'role',sid) ON CONFLICT DO NOTHING;
 END LOOP;
 END IF;
 PERFORM set_config('chob.change_source',coalesce(previous,''),true);
 RETURN (SELECT to_jsonb(e) FROM public.events e WHERE id=eid);
END $function$
;
DO $guard$ BEGIN IF (SELECT md5(prosrc) FROM pg_proc WHERE oid='public.chob_save_event_bundle(jsonb,jsonb,text)'::regprocedure)<>'b63cce695f402ae86a789fc6d744fae1' THEN RAISE EXCEPTION 'Company activity dependency changed: chob_save_event_bundle'; END IF; END $guard$;
CREATE OR REPLACE FUNCTION public.chob_save_event_bundle(payload jsonb, task_payload jsonb, expected_updated_at text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  actor uuid := auth.uid();
  event_id_value uuid := (payload->>'id')::uuid;
  existing public.events%ROWTYPE;
  saved public.events%ROWTYPE;
  task jsonb;
  task_id_value uuid;
  keep_ids uuid[] := '{}';
  artist_ids_value uuid[];
  stamp timestamp := clock_timestamp() AT TIME ZONE 'UTC';
BEGIN
  IF NOT EXISTS (SELECT 1 FROM public.users WHERE id=actor AND role IN ('admin','collaborator_fan','official_account','company_staff') AND backend_approved IS TRUE AND is_active IS TRUE AND email_verified IS TRUE) THEN
    RAISE EXCEPTION '仅启用且已验证邮箱的管理员可以保存活动。' USING ERRCODE='42501';
  END IF;
  IF event_id_value IS NULL OR jsonb_typeof(payload) IS DISTINCT FROM 'object' THEN RAISE EXCEPTION '活动编号或内容无效。'; END IF;
  IF jsonb_typeof(task_payload) IS DISTINCT FROM 'array' THEN RAISE EXCEPTION '事项列表格式不正确。'; END IF;
  IF jsonb_array_length(task_payload) > 100 THEN RAISE EXCEPTION '每个活动最多保存 100 条事项。'; END IF;
  IF coalesce(length(btrim(payload->>'title')),0) NOT BETWEEN 1 AND 200 THEN RAISE EXCEPTION '活动标题需为 1–200 字。'; END IF;
  IF coalesce(payload->>'status','') NOT IN ('draft','published','withdrawn') THEN RAISE EXCEPTION '活动发布状态无效。'; END IF;
  IF nullif(payload->>'date','') IS NULL AND NOT (coalesce(payload->'attributes'->'field_states'->>'date','')='tba' OR (payload->>'status'='draft' AND coalesce(payload->'attributes'->'field_states'->>'date','')='missing')) THEN RAISE EXCEPTION '请填写活动日期。'; END IF;
  IF nullif(payload->>'time','') IS NOT NULL AND nullif(payload->>'date','') IS NULL THEN RAISE EXCEPTION '填写活动时间时必须填写日期。'; END IF;
  IF nullif(payload->>'ticket_url','') IS NOT NULL AND payload->>'ticket_url' !~* '^https?://[^[:space:]]+$' THEN RAISE EXCEPTION '票务链接必须使用 http:// 或 https://。'; END IF;

  IF nullif(btrim(payload->>'location'),'') IS NULL AND NOT (coalesce(payload->'attributes'->'field_states'->>'location','')='tba' OR (payload->>'status'='draft' AND coalesce(payload->'attributes'->'field_states'->>'location','')='missing')) THEN RAISE EXCEPTION '场地必填。'; END IF;
  IF jsonb_typeof(payload->'attributes') IS DISTINCT FROM 'object' THEN RAISE EXCEPTION '活动扩展资料无效。'; END IF;
  IF nullif(btrim(payload->'attributes'->>'region'),'') IS NULL THEN RAISE EXCEPTION '地区必填。'; END IF;
  IF nullif(btrim(payload->>'location_region'),'') IS NULL THEN RAISE EXCEPTION '城市或线上直播必填。'; END IF;
  IF nullif(payload->>'participation_condition','') IS NULL THEN RAISE EXCEPTION '参与方式必填。'; END IF;
  IF jsonb_typeof(payload->'attributes'->'picture_urls') IS DISTINCT FROM 'array' THEN RAISE EXCEPTION '图片链接应为列表。'; END IF;
  IF jsonb_array_length(payload->'attributes'->'picture_urls') > 9 THEN RAISE EXCEPTION '最多 9 张活动图片。'; END IF;
  IF EXISTS(SELECT 1 FROM jsonb_array_elements_text(payload->'attributes'->'picture_urls') AS p(url) WHERE url IS NULL OR url !~* '^https?://[^[:space:]]+$') THEN RAISE EXCEPTION '图片链接必须使用 http:// 或 https://。'; END IF;
  SELECT coalesce(array_agg(value::uuid), '{}') INTO artist_ids_value
  FROM jsonb_array_elements_text(coalesce(payload->'artist_ids','[]'::jsonb));
  IF coalesce(array_length(artist_ids_value,1),0)=0 AND NOT coalesce((payload->'attributes'->'company_activity'->>'attendance'='all' AND nullif(btrim(payload->'attributes'->'company_activity'->>'company'),'') IS NOT NULL AND length(btrim(payload->'attributes'->'company_activity'->>'company'))<=150 AND payload->>'company'=btrim(payload->'attributes'->'company_activity'->>'company')),false) AND NOT (coalesce(payload->'attributes'->'field_states'->>'artist_ids','')='tba' OR (payload->>'status'='draft' AND coalesce(payload->'attributes'->'field_states'->>'artist_ids','')='missing')) AND NOT (payload->>'status'='draft' AND jsonb_array_length(coalesce(payload->'attributes'->'unmatched_import_names','[]'::jsonb))>0) THEN RAISE EXCEPTION '至少选择一位参与艺人。'; END IF;
  IF EXISTS (SELECT 1 FROM unnest(artist_ids_value) AS a(id) WHERE NOT EXISTS (SELECT 1 FROM public.artists ar WHERE ar.id=a.id)) THEN
    RAISE EXCEPTION '选择的艺人已不存在，请重新加载。';
  END IF;

  IF payload->>'status'='published' AND jsonb_array_length(coalesce(payload->'attributes'->'unmatched_import_names','[]'::jsonb))>0 THEN RAISE EXCEPTION '请先完成待匹配艺人，再发布。'; END IF;
   IF nullif(payload->'attributes'->>'end_date','') IS NOT NULL AND (payload->'attributes'->>'end_date')::date < (payload->>'date')::date THEN RAISE EXCEPTION '多日结束日期不能早于开始日期。'; END IF;
   IF payload->'attributes' ? 'prefer_activity_name' AND jsonb_typeof(payload->'attributes'->'prefer_activity_name')<>'boolean' THEN RAISE EXCEPTION '显示名称选项格式无效。'; END IF;
   -- chob-explicit-unknown
 -- 锁定活动，阻止两份旧表单覆盖彼此的活动与事项。
  SELECT * INTO existing FROM public.events WHERE id=event_id_value FOR UPDATE;
  IF FOUND THEN
    IF existing.updated_at IS DISTINCT FROM nullif(expected_updated_at,'')::timestamp THEN
      RAISE EXCEPTION '该活动已被修改，请关闭表单、刷新列表后重新编辑。';
    END IF;
    UPDATE public.events SET
      title=btrim(payload->>'title'), date=nullif(payload->>'date','')::date,
      time=nullif(payload->>'time','')::time, location=nullif(payload->>'location',''),
      location_region=nullif(payload->>'location_region',''), company=nullif(payload->>'company',''),
      artist_ids=artist_ids_value, event_type_id=nullif(payload->>'event_type_id','')::uuid,
      participation_condition=nullif(payload->>'participation_condition',''),
      description=payload->>'description', ticket_url=nullif(payload->>'ticket_url',''),
      status=payload->>'status', attributes=coalesce(attributes,'{}'::jsonb) || (payload->'attributes'), updated_at=stamp
    WHERE id=event_id_value RETURNING * INTO saved;
  ELSE
    IF expected_updated_at IS NOT NULL THEN RAISE EXCEPTION '活动已不存在，请重新加载。'; END IF;
    INSERT INTO public.events(id,title,date,time,location,location_region,company,artist_ids,event_type_id,
      participation_condition,description,ticket_url,status,created_by,created_at,updated_at,attributes)
    VALUES(event_id_value,btrim(payload->>'title'),nullif(payload->>'date','')::date,nullif(payload->>'time','')::time,
      nullif(payload->>'location',''),nullif(payload->>'location_region',''),nullif(payload->>'company',''),artist_ids_value,
      nullif(payload->>'event_type_id','')::uuid,nullif(payload->>'participation_condition',''),payload->>'description',
      nullif(payload->>'ticket_url',''),payload->>'status',actor,stamp,stamp,payload->'attributes') RETURNING * INTO saved;
  END IF;

  FOR task IN SELECT value FROM jsonb_array_elements(task_payload) LOOP
    task_id_value := (task->>'id')::uuid;
    IF task_id_value IS NULL OR task_id_value=ANY(keep_ids) THEN RAISE EXCEPTION '事项编号缺失或重复。'; END IF;
    keep_ids := array_append(keep_ids,task_id_value);
    IF coalesce(length(btrim(task->>'title')),0) NOT BETWEEN 1 AND 200 THEN RAISE EXCEPTION '事项标题需为 1–200 字。'; END IF;
    IF coalesce(task->>'task_type','') NOT IN ('ticketing','registration','booking','shopping','notification','other') THEN RAISE EXCEPTION '事项分类无效。'; END IF;
    IF coalesce(task->>'status','') NOT IN ('draft','published','withdrawn') THEN RAISE EXCEPTION '事项状态无效。'; END IF;
    IF nullif(task->>'action_url','') IS NOT NULL AND task->>'action_url' !~* '^https?://[^[:space:]]+$' THEN RAISE EXCEPTION '事项链接必须使用 http:// 或 https://。'; END IF;
    IF (nullif(task->>'start_time','') IS NOT NULL AND nullif(task->>'start_date','') IS NULL)
      OR (nullif(task->>'end_time','') IS NOT NULL AND nullif(task->>'end_date','') IS NULL) THEN RAISE EXCEPTION '填写事项时间时必须填写对应日期。'; END IF;
    IF EXISTS(SELECT 1 FROM public.tasks WHERE id=task_id_value AND event_id IS DISTINCT FROM event_id_value) THEN
      RAISE EXCEPTION '事项属于其他活动，不能转移覆盖。';
    END IF;
    INSERT INTO public.tasks(id,event_id,title,task_type,description,start_date,end_date,start_time,end_time,action_url,status,created_by,created_at,updated_at)
    VALUES(task_id_value,event_id_value,btrim(task->>'title'),task->>'task_type',task->>'description',
      nullif(task->>'start_date','')::date,nullif(task->>'end_date','')::date,
      nullif(task->>'start_time','')::time,nullif(task->>'end_time','')::time,
      nullif(task->>'action_url',''),task->>'status',actor,stamp,stamp)
    ON CONFLICT(id) DO UPDATE SET title=excluded.title,task_type=excluded.task_type,description=excluded.description,
      start_date=excluded.start_date,end_date=excluded.end_date,start_time=excluded.start_time,end_time=excluded.end_time,
      action_url=excluded.action_url,status=excluded.status,updated_at=excluded.updated_at
    WHERE public.tasks.event_id=event_id_value;
    IF NOT FOUND THEN RAISE EXCEPTION '事项归属已改变，请重新加载。'; END IF;
    IF task ? 'is_closed' AND jsonb_typeof(task->'is_closed')<>'boolean' THEN RAISE EXCEPTION '结束状态无效'; END IF;
    IF nullif(task->>'result_url','') IS NOT NULL AND (length(task->>'result_url')>2048 OR task->>'result_url' !~* '^https?://[^[:space:]]+$') THEN RAISE EXCEPTION '公示链接无效'; END IF;
    /* chob-task-completion-save-v1 */
    IF task ? 'closure_reason' AND (jsonb_typeof(task->'closure_reason')<>'string' OR task->>'closure_reason' NOT IN ('','sold_out','results_published','ended')) THEN RAISE EXCEPTION '事项结束原因无效'; END IF;
    UPDATE public.tasks SET
     closure_reason=CASE
      WHEN task ? 'is_closed' AND NOT (task->>'is_closed')::boolean THEN ''
      WHEN task ? 'closure_reason' THEN CASE
       WHEN task->>'closure_reason'<>'' THEN task->>'closure_reason'
       WHEN coalesce((task->>'is_closed')::boolean,false) THEN CASE WHEN task_type='ticketing' THEN 'sold_out' ELSE 'ended' END ELSE '' END
      WHEN coalesce((task->>'is_closed')::boolean,false) THEN coalesce(nullif(closure_reason,''),CASE WHEN task_type='ticketing' THEN 'sold_out' ELSE 'ended' END)
      ELSE closure_reason END,
     is_closed=CASE WHEN task ? 'is_closed' THEN (task->>'is_closed')::boolean
      WHEN task ? 'closure_reason' THEN task->>'closure_reason'<>'' ELSE is_closed END,
     result_url=coalesce(task->>'result_url',result_url)
    WHERE id=task_id_value AND event_id=event_id_value;
  END LOOP;
  DELETE FROM public.tasks WHERE event_id=event_id_value AND NOT(id=ANY(keep_ids));
  RETURN to_jsonb(saved);
END;
$function$
;
DO $guard$ BEGIN IF (SELECT md5(prosrc) FROM pg_proc WHERE oid='public.chob_public_feed()'::regprocedure)<>'10dc4375da2703d73adc38e6eb75fe3a' THEN RAISE EXCEPTION 'Company activity dependency changed: chob_public_feed'; END IF; END $guard$;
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
 SELECT coalesce(jsonb_agg(r||CASE WHEN nullif(btrim(e.attributes->'company_activity'->>'company'),'') IS NOT NULL AND (e.attributes->'company_activity'->>'attendance'='all' OR (e.attributes->'company_activity'->>'attendance'='unannounced' AND coalesce(cardinality(e.artist_ids),0)=0)) THEN jsonb_build_object('name',btrim(e.attributes->'company_activity'->>'company')||'艺人','artist_names',jsonb_build_array(btrim(e.attributes->'company_activity'->>'company')||'艺人'),'artist_count',greatest(coalesce(cardinality(e.artist_ids),0),1)) ELSE '{}'::jsonb END),'[]'::jsonb) INTO rows FROM jsonb_array_elements(rows) r LEFT JOIN public.events e ON e.id::text=CASE WHEN r->>'kind'='task' THEN r->>'event_id' ELSE r->>'id' END;
 RETURN chob_private.with_drama_cast_display(jsonb_set(base,'{records}',rows));
END $function$
;
commit;
