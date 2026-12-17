begin;
DO $guard$ BEGIN IF (SELECT md5(prosrc) FROM pg_proc WHERE oid='public.chob_save_announcement(jsonb)'::regprocedure)<>'246e90df2c32080b115cee33543c9998' THEN RAISE EXCEPTION 'Notice dependency changed'; END IF;END $guard$;
DO $guard$ BEGIN IF (SELECT md5(prosrc) FROM pg_proc WHERE oid='public.chob_public_feed_legacy034()'::regprocedure)<>'b436f6a618835885d552e6d3b203606d' THEN RAISE EXCEPTION 'Notice dependency changed'; END IF;END $guard$;
ALTER TABLE public.chob_announcements ADD COLUMN IF NOT EXISTS settings jsonb NOT NULL DEFAULT '{}';
CREATE OR REPLACE FUNCTION chob_private.notice_active(s jsonb) RETURNS boolean LANGUAGE plpgsql STABLE SET search_path='' AS $$
BEGIN RETURN (nullif(s->>'start_at','') IS NULL OR (s->>'start_at')::timestamptz<=now()) AND (nullif(s->>'end_at','') IS NULL OR (s->>'end_at')::timestamptz>now()); EXCEPTION WHEN OTHERS THEN RETURN false; END $$;
REVOKE ALL ON FUNCTION chob_private.notice_active(jsonb) FROM PUBLIC,anon,authenticated;
CREATE OR REPLACE FUNCTION chob_private.public_notice(a public.chob_announcements) RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$
SELECT jsonb_build_object('id',a.id,'event_id',CASE WHEN a.settings->>'managed'='true' THEN NULL ELSE a.event_id END,'title',a.title,'body',a.body,'source_url',a.source_url,'created_at',a.created_at,'updated_at',a.updated_at,'kind',a.kind,'published',a.published,'settings',a.settings||jsonb_build_object('linked_events',coalesce((SELECT jsonb_agg(jsonb_build_object('id',e.id,'title',e.title,'date',e.date,'venue',e.location,'city',e.location_region)) FROM public.events e WHERE e.id::text IN (SELECT jsonb_array_elements_text(CASE WHEN jsonb_typeof(a.settings->'event_ids')='array' THEN a.settings->'event_ids' ELSE '[]'::jsonb END)) AND e.status='published' AND e.attributes->>'admin_deleted_at' IS NULL AND (e.scheduled_publish_at IS NULL OR e.scheduled_publish_at<=now())),'[]'::jsonb)));
$$;
REVOKE ALL ON FUNCTION chob_private.public_notice(public.chob_announcements) FROM PUBLIC,anon,authenticated;


CREATE OR REPLACE FUNCTION public.chob_save_announcement(payload jsonb)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE s jsonb; starts timestamptz; ends timestamptz; result uuid:=nullif(payload->>'id','')::uuid; selected_event uuid:=nullif(payload->>'event_id','')::uuid;
BEGIN
 PERFORM chob_private.require_admin();
 /* managed-notices-v1: legacy automatic notices keep their original save path. */
 IF payload->'settings'->>'managed'='true' THEN
  s:=payload->'settings';
  IF octet_length(s::text)>100000 OR jsonb_typeof(s)<>'object' THEN RAISE EXCEPTION '公告设置过大或格式无效'; END IF;
  IF length(btrim(coalesce(payload->>'title',''))) NOT BETWEEN 1 AND 200 OR length(coalesce(payload->>'body',''))>20000 THEN RAISE EXCEPTION '请填写有效标题及正文（正文最多20000字）'; END IF;
  IF s->>'notice_type' NOT IN ('public','event') OR s->>'notice_type' IS NULL THEN RAISE EXCEPTION '请选择公共消息或活动消息'; END IF;
  IF s->>'priority' NOT IN ('P0','P1','P2','P3') OR s->>'priority' IS NULL THEN RAISE EXCEPTION '请选择重要程度'; END IF;
  IF jsonb_typeof(s->'event_ids') IS DISTINCT FROM 'array' OR jsonb_array_length(s->'event_ids')>50 THEN RAISE EXCEPTION '关联活动最多50场'; END IF;
  IF s->>'notice_type'='event' AND jsonb_array_length(s->'event_ids')=0 THEN RAISE EXCEPTION '活动消息必须关联至少一场活动'; END IF;
  IF s->>'notice_type'='public' AND jsonb_array_length(s->'event_ids')>0 THEN RAISE EXCEPTION '公共消息请填写影响范围；关联活动请选择活动消息'; END IF;
  IF EXISTS(SELECT 1 FROM jsonb_array_elements_text(s->'event_ids') x(id) WHERE NOT EXISTS(SELECT 1 FROM public.events e WHERE e.id::text=x.id AND e.status='published' AND e.attributes->>'admin_deleted_at' IS NULL)) THEN RAISE EXCEPTION '关联活动不存在或尚未公开'; END IF;
  IF jsonb_typeof(s->'channels') IS DISTINCT FROM 'array' OR jsonb_array_length(s->'channels')=0 OR EXISTS(SELECT 1 FROM jsonb_array_elements_text(s->'channels') x(v) WHERE v IS NULL OR v NOT IN ('web','mini')) THEN RAISE EXCEPTION '请选择展示平台'; END IF;
  IF jsonb_typeof(s->'images') IS DISTINCT FROM 'array' OR jsonb_array_length(s->'images')>9 THEN RAISE EXCEPTION '公告图片最多9张'; END IF;
  IF EXISTS(SELECT 1 FROM jsonb_array_elements_text(s->'images') x(v) WHERE v IS NULL OR length(v)>2048 OR v !~* '^https?://[^[:space:]]+$') THEN RAISE EXCEPTION '图片地址必须是完整网页链接'; END IF;
  IF jsonb_typeof(s->'sources') IS DISTINCT FROM 'array' OR jsonb_array_length(s->'sources')>10 THEN RAISE EXCEPTION '信息来源最多10条'; END IF;
  IF EXISTS(SELECT 1 FROM jsonb_array_elements(s->'sources') x(v) WHERE length(coalesce(v->>'name',''))>100 OR coalesce(v->>'url','') !~* '^https?://[^[:space:]]+$' OR length(v->>'url')>2048) THEN RAISE EXCEPTION '请填写有效来源链接'; END IF;
  IF coalesce((s->>'popup')::boolean,false) AND s->>'priority' NOT IN ('P0','P1') THEN RAISE EXCEPTION '一般提醒和普通公告不自动弹窗'; END IF;
  IF coalesce((s->>'alert_revision')::integer,1) NOT BETWEEN 1 AND 100000 THEN RAISE EXCEPTION '提醒更新编号无效'; END IF;
  IF nullif(s->>'start_at','') IS NOT NULL THEN starts:=(s->>'start_at')::timestamptz; END IF;
  IF nullif(s->>'end_at','') IS NOT NULL THEN ends:=(s->>'end_at')::timestamptz; END IF;
  IF starts IS NOT NULL AND ends IS NOT NULL AND ends<=starts THEN RAISE EXCEPTION '结束时间必须晚于开始时间'; END IF;
  IF result IS NOT NULL AND NOT EXISTS(SELECT 1 FROM public.chob_announcements WHERE id=result) THEN RAISE EXCEPTION '公告已不存在，请刷新'; END IF;
  IF result IS NULL THEN
   INSERT INTO public.chob_announcements(title,body,source_url,event_id,published,kind,settings) VALUES(btrim(payload->>'title'),coalesce(payload->>'body',''),coalesce(s->'sources'->0->>'url',''),nullif(s->'event_ids'->>0,'')::uuid,coalesce((payload->>'published')::boolean,false),'general',s) RETURNING id INTO result;
  ELSE UPDATE public.chob_announcements SET title=btrim(payload->>'title'),body=coalesce(payload->>'body',''),source_url=coalesce(s->'sources'->0->>'url',''),event_id=nullif(s->'event_ids'->>0,'')::uuid,published=coalesce((payload->>'published')::boolean,false),settings=s,updated_at=now() WHERE id=result;
  END IF;
  RETURN result;
 END IF;


 IF length(btrim(coalesce(payload->>'title',''))) NOT BETWEEN 1 AND 200 THEN RAISE EXCEPTION '公告标题需为 1–200 字。'; END IF;
 IF coalesce(payload->>'source_url','')<>'' AND payload->>'source_url' !~* '^https?://[^[:space:]]+$' THEN RAISE EXCEPTION '消息来源必须是有效网页链接。'; END IF;
 IF selected_event IS NOT NULL AND NOT EXISTS(SELECT 1 FROM public.events WHERE id=selected_event) THEN RAISE EXCEPTION '关联活动不存在。'; END IF;
 IF result IS NOT NULL AND NOT EXISTS(SELECT 1 FROM public.chob_announcements WHERE id=result) THEN RAISE EXCEPTION '公告已不存在，请刷新。'; END IF;
 IF selected_event IS NOT NULL AND coalesce((payload->>'published')::boolean,true)
 AND (coalesce(payload->>'kind',(SELECT kind FROM public.chob_announcements WHERE id=result))='postponement'
 OR (coalesce(payload->>'title','')||' '||coalesce(payload->>'body','')) LIKE '%延期%') THEN
  RETURN chob_private.upsert_postponement_notice(selected_event,payload->>'title',payload->>'body',payload->>'source_url');
 END IF;
 IF result IS NULL THEN
  INSERT INTO public.chob_announcements(title,body,source_url,event_id,published,kind)
  VALUES(btrim(payload->>'title'),coalesce(payload->>'body',''),coalesce(payload->>'source_url',''),selected_event,coalesce((payload->>'published')::boolean,true),coalesce(nullif(payload->>'kind',''),'general')) RETURNING id INTO result;
 ELSE
  UPDATE public.chob_announcements SET title=btrim(payload->>'title'),body=coalesce(payload->>'body',''),source_url=coalesce(payload->>'source_url',''),event_id=selected_event,published=coalesce((payload->>'published')::boolean,true),updated_at=now() WHERE id=result;
 END IF;
 RETURN result;
END $function$
;
CREATE OR REPLACE FUNCTION public.chob_public_feed_legacy034()
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
 WITH published AS (
 SELECT e.*, coalesce(e.attributes,'{}'::jsonb) AS attrs FROM public.events e
 WHERE e.status='published' AND e.attributes->>'admin_deleted_at' IS NULL AND (e.scheduled_publish_at IS NULL OR e.scheduled_publish_at<=now())
 ), event_rows AS (
 SELECT e.id, jsonb_build_object(
 'id',e.id,'kind','event','date',e.date,'end_date',coalesce(e.attrs->>'end_date',''),
 'name',coalesce(nullif(e.attrs->>'unmatched_artist',''),(SELECT string_agg(coalesce(nullif(btrim(a.en_name),''),a.name),' / ' ORDER BY a.name) FROM public.artists a WHERE a.id=ANY(e.artist_ids)),'待补充艺人'),
 'artist_types',(/* artist-category-inline-plan-v1 */ WITH requested AS (
  SELECT value id FROM jsonb_array_elements_text(CASE WHEN jsonb_typeof(e.attrs->'artist_selections')='array' THEN
   CASE WHEN jsonb_array_length(e.attrs->'artist_selections')>0 THEN e.attrs->'artist_selections' ELSE to_jsonb(coalesce(e.artist_ids,'{}'::uuid[])) END
   ELSE to_jsonb(coalesce(e.artist_ids,'{}'::uuid[])) END)
 ), chosen AS (
  SELECT a.* FROM (SELECT DISTINCT CASE WHEN id ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN id::uuid END AS id FROM requested) wanted CROSS JOIN LATERAL (SELECT a.* FROM public.artists a WHERE a.id=wanted.id OFFSET 0) a
 ), chosen_cp AS (
  SELECT c.* FROM (SELECT DISTINCT CASE WHEN id ~ '^cp:[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN substring(id from 4)::uuid END AS id FROM requested) wanted CROSS JOIN LATERAL (SELECT c.* FROM public.cp_pairs c WHERE c.id=wanted.id OFFSET 0) c
 ), members AS (
  SELECT unnest(group_member_ids) id FROM chosen
  UNION SELECT artist_1_id FROM chosen_cp UNION SELECT artist_2_id FROM chosen_cp
 ), direct AS (
  SELECT * FROM chosen WHERE id NOT IN(SELECT id FROM members)
 ), catalog_values AS (
  SELECT unnest(coalesce(a.categories,'{}'::text[]) || CASE WHEN a.group_kind='band' THEN ARRAY['BAND'] ELSE '{}'::text[] END) value
  FROM direct a
  UNION ALL SELECT value FROM public.artists a JOIN members m ON m.id=a.id
   CROSS JOIN LATERAL unnest(coalesce(a.categories,'{}'::text[]) || CASE WHEN a.group_kind='band' THEN ARRAY['BAND'] ELSE '{}'::text[] END) value
   WHERE (CASE lower(btrim(value))
 WHEN 'idol' THEN 'IDOL' WHEN '男女团' THEN 'IDOL'
 WHEN 'group' THEN 'GROUP' WHEN 'goup' THEN 'IDOL' WHEN 'ensemble' THEN 'GROUP' WHEN '组合' THEN 'GROUP'
 WHEN 'band' THEN 'BAND' WHEN '乐队' THEN 'BAND'
 WHEN 'actor' THEN 'ACTOR' WHEN '演员' THEN 'ACTOR'
 WHEN 'singer' THEN 'SINGER' WHEN '歌手' THEN 'SINGER'
 WHEN 'bl' THEN 'BL' WHEN 'bl演员' THEN 'BL' WHEN '泰腐' THEN 'BL'
 WHEN 'gl' THEN 'GL' WHEN 'gl演员' THEN 'GL' WHEN '泰百' THEN 'GL'
 WHEN 'music' THEN 'MUSIC' WHEN '音乐' THEN 'MUSIC'
 WHEN 'cp' THEN 'CP' WHEN 'other' THEN 'OTHER' WHEN '其他' THEN 'OTHER' ELSE '' END) NOT IN ('IDOL','GROUP')
 ), stored_values AS (
  SELECT jsonb_array_elements_text(CASE jsonb_typeof(e.attrs->'artist_types') WHEN 'array' THEN e.attrs->'artist_types' WHEN 'string' THEN jsonb_build_array(e.attrs->>'artist_types') ELSE '[]'::jsonb END) value
  UNION ALL SELECT e.attrs->>'artist_type' WHERE nullif(btrim(e.attrs->>'artist_type'),'') IS NOT NULL
 ), all_values AS (
  SELECT value FROM catalog_values WHERE (CASE lower(btrim(value))
 WHEN 'idol' THEN 'IDOL' WHEN '男女团' THEN 'IDOL'
 WHEN 'group' THEN 'GROUP' WHEN 'goup' THEN 'IDOL' WHEN 'ensemble' THEN 'GROUP' WHEN '组合' THEN 'GROUP'
 WHEN 'band' THEN 'BAND' WHEN '乐队' THEN 'BAND'
 WHEN 'actor' THEN 'ACTOR' WHEN '演员' THEN 'ACTOR'
 WHEN 'singer' THEN 'SINGER' WHEN '歌手' THEN 'SINGER'
 WHEN 'bl' THEN 'BL' WHEN 'bl演员' THEN 'BL' WHEN '泰腐' THEN 'BL'
 WHEN 'gl' THEN 'GL' WHEN 'gl演员' THEN 'GL' WHEN '泰百' THEN 'GL'
 WHEN 'music' THEN 'MUSIC' WHEN '音乐' THEN 'MUSIC'
 WHEN 'cp' THEN 'CP' WHEN 'other' THEN 'OTHER' WHEN '其他' THEN 'OTHER' ELSE '' END) NOT IN ('','CP')
  UNION ALL SELECT value FROM stored_values
  WHERE (NOT EXISTS(SELECT 1 FROM chosen) AND NOT EXISTS(SELECT 1 FROM chosen_cp)) OR (
   NOT EXISTS(SELECT 1 FROM catalog_values WHERE (CASE lower(btrim(value))
 WHEN 'idol' THEN 'IDOL' WHEN '男女团' THEN 'IDOL'
 WHEN 'group' THEN 'GROUP' WHEN 'goup' THEN 'IDOL' WHEN 'ensemble' THEN 'GROUP' WHEN '组合' THEN 'GROUP'
 WHEN 'band' THEN 'BAND' WHEN '乐队' THEN 'BAND'
 WHEN 'actor' THEN 'ACTOR' WHEN '演员' THEN 'ACTOR'
 WHEN 'singer' THEN 'SINGER' WHEN '歌手' THEN 'SINGER'
 WHEN 'bl' THEN 'BL' WHEN 'bl演员' THEN 'BL' WHEN '泰腐' THEN 'BL'
 WHEN 'gl' THEN 'GL' WHEN 'gl演员' THEN 'GL' WHEN '泰百' THEN 'GL'
 WHEN 'music' THEN 'MUSIC' WHEN '音乐' THEN 'MUSIC'
 WHEN 'cp' THEN 'CP' WHEN 'other' THEN 'OTHER' WHEN '其他' THEN 'OTHER' ELSE '' END) NOT IN ('','CP'))
   AND (CASE lower(btrim(value))
 WHEN 'idol' THEN 'IDOL' WHEN '男女团' THEN 'IDOL'
 WHEN 'group' THEN 'GROUP' WHEN 'goup' THEN 'IDOL' WHEN 'ensemble' THEN 'GROUP' WHEN '组合' THEN 'GROUP'
 WHEN 'band' THEN 'BAND' WHEN '乐队' THEN 'BAND'
 WHEN 'actor' THEN 'ACTOR' WHEN '演员' THEN 'ACTOR'
 WHEN 'singer' THEN 'SINGER' WHEN '歌手' THEN 'SINGER'
 WHEN 'bl' THEN 'BL' WHEN 'bl演员' THEN 'BL' WHEN '泰腐' THEN 'BL'
 WHEN 'gl' THEN 'GL' WHEN 'gl演员' THEN 'GL' WHEN '泰百' THEN 'GL'
 WHEN 'music' THEN 'MUSIC' WHEN '音乐' THEN 'MUSIC'
 WHEN 'cp' THEN 'CP' WHEN 'other' THEN 'OTHER' WHEN '其他' THEN 'OTHER' ELSE '' END) NOT IN ('','CP','IDOL','GROUP')
  )
 ), labels AS (
  SELECT CASE (CASE lower(btrim(value))
 WHEN 'idol' THEN 'IDOL' WHEN '男女团' THEN 'IDOL'
 WHEN 'group' THEN 'GROUP' WHEN 'goup' THEN 'IDOL' WHEN 'ensemble' THEN 'GROUP' WHEN '组合' THEN 'GROUP'
 WHEN 'band' THEN 'BAND' WHEN '乐队' THEN 'BAND'
 WHEN 'actor' THEN 'ACTOR' WHEN '演员' THEN 'ACTOR'
 WHEN 'singer' THEN 'SINGER' WHEN '歌手' THEN 'SINGER'
 WHEN 'bl' THEN 'BL' WHEN 'bl演员' THEN 'BL' WHEN '泰腐' THEN 'BL'
 WHEN 'gl' THEN 'GL' WHEN 'gl演员' THEN 'GL' WHEN '泰百' THEN 'GL'
 WHEN 'music' THEN 'MUSIC' WHEN '音乐' THEN 'MUSIC'
 WHEN 'cp' THEN 'CP' WHEN 'other' THEN 'OTHER' WHEN '其他' THEN 'OTHER' ELSE '' END)
  WHEN 'IDOL' THEN '男女团' WHEN 'GROUP' THEN '组合' WHEN 'BAND' THEN '乐队'
  WHEN 'ACTOR' THEN '演员' WHEN 'SINGER' THEN '歌手' WHEN 'BL' THEN 'BL' WHEN 'GL' THEN 'GL'
  WHEN 'CP' THEN 'CP' WHEN 'OTHER' THEN '其他' WHEN 'MUSIC' THEN '音乐' ELSE btrim(value) END label FROM all_values
 ) SELECT coalesce(jsonb_agg(DISTINCT label) FILTER(WHERE label<>''),'[]'::jsonb) FROM labels),'artist_count',chob_private.event_artist_count(e.artist_ids,e.attrs),'artist_selections',coalesce(e.attrs->'artist_selections','[]'::jsonb),'artist_ids',e.artist_ids,'artist_names',(SELECT coalesce(jsonb_agg(coalesce(nullif(btrim(a.en_name),''),a.name)),'[]'::jsonb) FROM public.artists a WHERE a.id=ANY(e.artist_ids)),
 'participation_condition',e.participation_condition,'participation_label',coalesce((SELECT to_jsonb(c)->>'name' FROM public.participation_conditions c WHERE c.code=e.participation_condition LIMIT 1),e.participation_condition),'participation_rules',coalesce(e.description,''),'region',CASE e.attrs->>'region' WHEN '中国' THEN 'china' WHEN '泰国' THEN 'thailand' WHEN '其他国家或地区' THEN 'oversea' WHEN '线上' THEN 'oversea' ELSE coalesce(e.attrs->>'region','thailand') END,
 'category',coalesce(e.attrs->>'category',CASE e.attrs->>'artist_type' WHEN 'BL演员' THEN 'bl' WHEN 'GL演员' THEN 'gl' WHEN '歌手' THEN 'singer' WHEN '乐队' THEN 'band' WHEN '男女团' THEN 'idol' WHEN 'IDOL' THEN 'idol' WHEN 'idol' THEN 'idol' WHEN 'GROUP' THEN 'group' WHEN 'group' THEN 'group' WHEN '组合' THEN 'group' WHEN '演员' THEN 'actor' ELSE 'other' END),
 'prefer_activity_name',coalesce(e.attrs->'prefer_activity_name','false'::jsonb),'event_title',e.title,'activity',e.title,'type',coalesce((SELECT to_jsonb(t)->>'name' FROM public.event_type_definitions t WHERE t.id=e.event_type_id),'其他'),
 'activity_type',public.chob_activity_category(coalesce(e.attrs->>'activity_category',(SELECT to_jsonb(t)->>'name' FROM public.event_type_definitions t WHERE t.id=e.event_type_id))), 'time',coalesce(nullif(e.attrs->>'time_text',''),e.time::text,''),
 'venue',e.location,'city',e.location_region,'company',e.company,'note',coalesce(e.attrs->>'note',e.description,''),
 'link',e.ticket_url,'images',coalesce(e.attrs->'picture_urls','[]'::jsonb),'isofficial',coalesce(e.attrs->'isofficial',to_jsonb(e)->'is_official','false'::jsonb),
 'roll_call',coalesce(e.attrs->'roll_call','false'::jsonb),'recurring_daily',coalesce(e.attrs->'recurring_daily','false'::jsonb),
 'event_status',CASE WHEN e.cancelled_at IS NOT NULL THEN 'cancelled' ELSE coalesce(e.attrs->>'event_status','active') END,
 'postponed_to_date',coalesce(e.attrs->>'postponed_to_date',''),'original_date',coalesce(e.attrs->>'original_date',''),
 'related_event_id',e.attrs->>'related_event_id','user_task',coalesce(e.attrs->'user_task','{}'::jsonb),'updated_at',e.updated_at,
 'pending_fields',coalesce((SELECT jsonb_agg(DISTINCT field) FROM public.chob_corrections c CROSS JOIN LATERAL unnest(c.fields) field WHERE c.event_id=e.id AND c.status='pending'),'[]'::jsonb)
 ) AS record FROM published e
 ), records AS (
 SELECT record FROM event_rows
 UNION ALL SELECT e.record || jsonb_build_object('id',t.id,'event_id',t.event_id,'kind','task','task_type',t.task_type,'is_closed',t.is_closed,'result_url',t.result_url,'date',t.start_date,'end_date',t.end_date,'time',t.start_time,'end_time',t.end_time,'activity',t.title,'note',t.description,'link',t.action_url,'action_url',t.action_url,'steps',coalesce(t.description,''))
 FROM public.tasks t JOIN event_rows e ON e.id=t.event_id WHERE t.status='published' AND t.start_date IS NOT NULL AND (t.end_date IS NOT NULL OR t.task_type='ticketing')
 )
 SELECT jsonb_build_object('records',coalesce((SELECT jsonb_agg(record) FROM records),'[]'::jsonb),
 'artists',coalesce((SELECT jsonb_agg(jsonb_build_object('id',a.id,'name',coalesce(nullif(btrim(a.en_name),''),a.name),'company',a.company,'categories',a.categories,'aliases',a.aliases,'base_name',a.name,'full_name',a.full_name,'group_kind',a.group_kind,'group_member_ids',a.group_member_ids)) FROM public.artists a WHERE a.deleted_at IS NULL),'[]'::jsonb) || coalesce((SELECT jsonb_agg(jsonb_build_object('id','cp:'||c.id::text,'name',c.cp_name,'aliases',c.aliases,'company','','categories',jsonb_build_array('CP'),'member_ids',jsonb_build_array(c.artist_1_id,c.artist_2_id))) FROM public.cp_pairs c WHERE c.deleted_at IS NULL),'[]'::jsonb),
 'types',(SELECT jsonb_agg(jsonb_build_object('id',id,'name',name)) FROM (VALUES ('music','演出舞台'),('screen','影视宣传'),('interaction','站台活动'),('awards','颁奖红毯'),('broadcast','线上直播'),('other','其他')) AS kinds(id,name)),
 'conditions',coalesce((SELECT jsonb_agg(jsonb_build_object('code',t.code,'name',to_jsonb(t)->>'name')) FROM public.participation_conditions t),'[]'::jsonb),
 'announcements',coalesce((SELECT jsonb_agg(chob_private.public_notice(a) ORDER BY coalesce(a.settings->>'priority','P3'),a.created_at DESC) FROM public.chob_announcements a WHERE a.published AND chob_private.notice_active(a.settings)),'[]'::jsonb));
$function$
;
commit;

