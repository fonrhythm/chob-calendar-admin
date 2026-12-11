begin;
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
  IF coalesce(array_length(artist_ids_value,1),0)=0 AND NOT (coalesce(payload->'attributes'->'field_states'->>'artist_ids','')='tba' OR (payload->>'status'='draft' AND coalesce(payload->'attributes'->'field_states'->>'artist_ids','')='missing')) AND NOT (payload->>'status'='draft' AND jsonb_array_length(coalesce(payload->'attributes'->'unmatched_import_names','[]'::jsonb))>0) THEN RAISE EXCEPTION '至少选择一位参与艺人。'; END IF;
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
CREATE OR REPLACE FUNCTION public.chob_drama_save(payload jsonb, expected_version integer DEFAULT 0)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare sid uuid := coalesce(nullif(payload->>'id','')::uuid,gen_random_uuid()); current_row public.drama_series; c jsonb;r jsonb;ep integer;total integer;per_release integer;interval_days integer;first_day date;rule_id text;tz text;tm time;weekly boolean;days jsonb;phase jsonb;candidate date;release_day boolean;batch integer;phase_dates text[];
begin
 if chob_private.backend_role() is null then raise exception '仅管理员可以执行此操作' using errcode='42501';end if;
 select * into current_row from public.drama_series where id=sid for update;
 if found then
  if not chob_private.can_write_drama(sid) then raise exception '无权修改此剧集' using errcode='42501';end if;
  if current_row.version is distinct from expected_version then raise exception '资料已被更新，请刷新后重试' using errcode='40001'; end if;
  if exists(select 1 from public.drama_notices where series_id=sid) and coalesce(current_row.data->'rules','[]'::jsonb)<>coalesce(payload->'rules','[]'::jsonb) then raise exception '已有变动历史，请使用单集调整，不能覆盖排期规则';end if;
 else
  if expected_version is distinct from 0 then raise exception '记录不存在，请刷新' using errcode='40001';end if;
 end if;
 if jsonb_typeof(coalesce(payload->'types','[]'::jsonb))<>'array' or exists(select 1 from jsonb_array_elements_text(coalesce(payload->'types','[]'::jsonb)) x where x not in ('Boys Love','Girls Love','BG','Bromance','群像','其他')) then raise exception '类型无效';end if;
 if jsonb_typeof(coalesce(payload->'cast','[]'::jsonb))<>'array' or jsonb_typeof(coalesce(payload->'rules','[]'::jsonb))<>'array' then raise exception '卡司或排期格式无效';end if;
 insert into public.drama_series(id,data) values(sid,payload||jsonb_build_object('id',sid))
 on conflict(id) do update set data=excluded.data,version=public.drama_series.version+1,updated_at=now();
 delete from public.drama_cast where series_id=sid;
 for c in select value from jsonb_array_elements(coalesce(payload->'cast','[]'::jsonb)) loop
  insert into public.drama_cast(series_id,artist_id,role_name,is_lead) values(sid,(c->>'artistId')::uuid,coalesce(c->>'role',''),coalesce((c->>'lead')::boolean,false));
 end loop;
 if not exists(select 1 from public.drama_notices where series_id=sid) then
  delete from public.drama_airings where series_id=sid;
  delete from public.drama_rules where series_id=sid;
  for r in select value from jsonb_array_elements(coalesce(payload->'rules','[]'::jsonb)) loop
   rule_id:=r->>'id'; if coalesce(rule_id,'')='' then raise exception '排期规则缺少 ID';end if;
   insert into public.drama_rules(series_id,id,platform_id,data) values(sid,rule_id,r->>'platformId',r);
   if coalesce(r->>'premiere','')='' then continue;end if;
   first_day:=(r->>'premiere')::date;total:=case when r->>'totalEpisodesUnknown'='true' then 1000 else (r->>'totalEpisodes')::integer end;per_release:=coalesce((r->>'episodesPerRelease')::integer,1);interval_days:=coalesce((r->>'intervalDays')::integer,7);
   if total is null or total not between 1 and 1000 or per_release not between 1 and 1000 or interval_days not between 1 and 1000 then raise exception '集数和周期必须在 1–1000 之间';end if;
   tz:=r->>'timezone';tm:=(r->>'time')::time;
   if tm is null or not exists(select 1 from pg_catalog.pg_timezone_names where name=tz) then raise exception '时间或时区无效';end if;
   weekly:=r ? 'weekdays';
   if weekly then
    days:=r->'weekdays';
    if jsonb_typeof(days)<>'array' then raise exception '请选择播出日';end if;
    if jsonb_array_length(days)=0 or exists(select 1 from jsonb_array_elements(days) d where d::text not in ('0','1','2','3','4','5','6')) then raise exception '播出日无效';end if;
    
   end if;
   if jsonb_typeof(coalesce(r->'phases','[]'::jsonb))<>'array' then raise exception '播出阶段格式无效';end if;
   phase_dates:=array[]::text[];
   for phase in select value from jsonb_array_elements(coalesce(r->'phases','[]'::jsonb)) loop
    if not weekly or coalesce(phase->>'from','')='' or (phase->>'from')::date<first_day or phase->>'from'=any(phase_dates) then raise exception '调整生效日不能早于首播日且不能重复';end if;
    phase_dates:=array_append(phase_dates,phase->>'from');
    if jsonb_typeof(phase->'weekdays') is distinct from 'array' then raise exception '调整播出日无效';end if;
    if jsonb_array_length(phase->'weekdays')=0 or exists(select 1 from jsonb_array_elements(phase->'weekdays') d where d::text not in ('0','1','2','3','4','5','6')) then raise exception '调整播出日无效';end if;
   end loop;
   if weekly then
    days:=r->'weekdays';
    select value into phase from jsonb_array_elements(coalesce(r->'phases','[]'::jsonb)) where (value->>'from')::date=first_day limit 1;
    if found then days:=phase->'weekdays';end if;
    if not days @> jsonb_build_array(extract(dow from first_day)::integer) then raise exception '首播日期必须属于选定的播出日';end if;
   end if;
   ep:=1;candidate:=first_day;
   while ep<=total loop
    exit when r->>'totalEpisodesUnknown'='true' and candidate>greatest(first_day,current_date)+90;
    if weekly then
     days:=r->'weekdays';
     select value into phase from jsonb_array_elements(coalesce(r->'phases','[]'::jsonb)) where (value->>'from')::date<=candidate order by (value->>'from')::date desc limit 1;
     if found then days:=phase->'weekdays';end if;
     release_day:=days @> jsonb_build_array(extract(dow from candidate)::integer);
    else release_day:=true;end if;
    if release_day then
     for batch in 1..per_release loop
      exit when ep>total;
      insert into public.drama_airings(id,series_id,rule_id,episode,platform_id,air_date,air_time,timezone,confidence)
      values(sid::text||':'||rule_id||':'||ep,sid,rule_id,ep,r->>'platformId',candidate,tm,tz,case when ep=1 then 'confirmed' else 'calculated' end);
      ep:=ep+1;
     end loop;
    end if;
    candidate:=candidate+case when weekly then 1 else interval_days end;
   end loop;
  end loop;
 end if;
 return (select jsonb_build_object('id',id,'version',version,'data',data) from public.drama_series where id=sid);
end $function$
;
CREATE OR REPLACE FUNCTION public.chob_drama_change(airing_id text, new_date date, new_time time without time zone, content text, expected_version integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare old public.drama_airings; s public.drama_series;nid uuid:=gen_random_uuid();new_id text;original_json jsonb;replacement_json jsonb;notice_json jsonb;result jsonb;
begin
 if chob_private.backend_role() is null then raise exception '仅管理员可以执行此操作' using errcode='42501';end if;
 select * into old from public.drama_airings where id=airing_id;
 if not found then raise exception '播出记录不存在';end if;
 if not chob_private.can_write_drama(old.series_id) then raise exception '无权更改此剧集' using errcode='42501';end if;
 select * into s from public.drama_series where id=old.series_id for update;
 if s.version is distinct from expected_version then raise exception '资料已被更新，请刷新' using errcode='40001';end if;
 select * into old from public.drama_airings where id=airing_id for update;
 if old.status<>'scheduled' then raise exception '原记录已调整，请选择最新播出记录';end if;
 if new_date is null or new_time is null or coalesce(btrim(content),'')='' then raise exception '请填写新日期、时间和变动说明';end if;
 new_id:=old.id||':change:'||nid;
 original_json:=jsonb_build_object('id',old.id,'dramaId',old.series_id,'ruleId',old.rule_id,'episode',old.episode,'platformId',old.platform_id,'date',old.air_date,'time',left(old.air_time::text,5),'timezone',old.timezone,'confidence',old.confidence,'status','changed','announcementId',nid);
 replacement_json:=original_json||jsonb_build_object('id',new_id,'date',new_date,'time',left(new_time::text,5),'status','scheduled','confidence','confirmed','replacesId',old.id);
 notice_json:=jsonb_build_object('id',nid,'content',content,'dramaId',old.series_id,'affectedEpisodes',jsonb_build_array(old.episode),'originalDate',old.air_date,'updatedDate',new_date);
 result:=jsonb_build_object('original',original_json,'replacement',replacement_json,'announcement',notice_json);
 insert into public.drama_notices(id,series_id,episode,content,change) values(nid,old.series_id,old.episode,content,result);
 update public.drama_airings set status='changed',announcement_id=nid where id=old.id;
 insert into public.drama_airings(id,series_id,rule_id,episode,platform_id,air_date,air_time,timezone,status,confidence,replaces_id,announcement_id)
 values(new_id,old.series_id,old.rule_id,old.episode,old.platform_id,new_date,new_time,old.timezone,'scheduled','confirmed',old.id,nid);
 update public.drama_series set version=version+1,updated_at=now() where id=old.series_id;
 return result;
end $function$
;
CREATE OR REPLACE FUNCTION public.chob_review_drama(target uuid, decision text, response text DEFAULT ''::text, approved_payload jsonb DEFAULT NULL::jsonb, expected_version integer DEFAULT 0)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare item public.drama_submissions;
begin
 if not chob_private.can_review_content() then raise exception '仅管理员可审核' using errcode='42501'; end if;
 if decision is null or decision not in ('approved','rejected') or response is null or length(response)>4000 then raise exception '审核结果无效'; end if;
 select * into item from public.drama_submissions where id=target for update;
 if not found or item.status<>'pending' then raise exception '投稿已处理或不存在'; end if;
 if decision='approved' then
  if approved_payload is null or (item.kind='correction' and approved_payload->>'id' is distinct from item.series_id::text) then raise exception '请先编辑并确认审核资料'; end if;
  perform public.chob_drama_save(approved_payload,expected_version);
 end if;
 update public.drama_submissions set status=decision,reply=response,resolved_by=auth.uid(),resolved_at=now() where id=target;
end $function$
;
CREATE OR REPLACE FUNCTION public.chob_reply_submission(target uuid, response text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE item public.chob_submission_reviews; message text:=btrim(response);
BEGIN
 IF NOT chob_private.can_review_content() THEN RAISE EXCEPTION '没有审核权限' USING ERRCODE='42501';END IF;
 IF message IS NULL OR length(message)=0 OR length(message)>2000 THEN RAISE EXCEPTION '回复须为1至2000字'; END IF;
 SELECT * INTO item FROM public.chob_submission_reviews WHERE id=target FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION '投稿不存在'; END IF;
 IF item.status='pending' THEN RAISE EXCEPTION '请先完成审核'; END IF;
 IF length(coalesce(item.reply,''))+length(message)>20000 THEN RAISE EXCEPTION '回复记录已达上限'; END IF;
 UPDATE public.chob_submission_reviews SET reply=concat_ws(E'\n\n',nullif(item.reply,''),'补充回复（'||to_char(now() AT TIME ZONE 'Asia/Shanghai','YYYY-MM-DD HH24:MI')||'）：'||message) WHERE id=target;
 INSERT INTO public.chob_messages(user_id,event_id,content) VALUES(item.user_id,item.event_id,'投稿补充回复：'||message);
END $function$
;
CREATE OR REPLACE FUNCTION public.chob_review_submission(target uuid, decision text, response text DEFAULT ''::text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE item public.chob_submission_reviews;
BEGIN
 IF NOT chob_private.can_review_content() THEN RAISE EXCEPTION '没有审核权限' USING ERRCODE='42501';END IF;
 IF decision IS NULL OR decision NOT IN ('approved','rejected') OR length(response)>4000 THEN RAISE EXCEPTION '审核结果无效'; END IF;
 SELECT * INTO item FROM public.chob_submission_reviews WHERE id=target FOR UPDATE;
 IF NOT FOUND OR item.status<>'pending' THEN RAISE EXCEPTION '投稿已处理或不存在'; END IF;
 PERFORM 1 FROM public.events WHERE id=item.event_id AND status='draft' FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION '活动状态已改变，请先核对'; END IF;
 -- chob-submission-review-atomic038: approval, event, tasks and message commit together.
 UPDATE public.chob_submission_reviews SET status=decision,reply=response,resolved_by=auth.uid(),resolved_at=now() WHERE id=target;
 IF decision='approved' THEN
  UPDATE public.events SET status='published',updated_at=clock_timestamp() AT TIME ZONE 'UTC' WHERE id=item.event_id;
  UPDATE public.tasks SET status='published',updated_at=clock_timestamp() AT TIME ZONE 'UTC' WHERE event_id=item.event_id;
 END IF;
 
 INSERT INTO public.chob_messages(user_id,event_id,content) VALUES(item.user_id,item.event_id,CASE WHEN decision='approved' THEN '投稿已通过' ELSE '投稿已拒绝' END||'：'||response);
END $function$
;
create policy chob_team_content_read on public.drama_cast for select to authenticated using(chob_private.can_read_drama(series_id));
create policy chob_team_content_read on public.drama_rules for select to authenticated using(chob_private.can_read_drama(series_id));
create policy chob_team_content_read on public.drama_airings for select to authenticated using(chob_private.can_read_drama(series_id));
create policy chob_team_content_read on public.drama_notices for select to authenticated using(chob_private.can_read_drama(series_id));
create policy chob_team_content_read on public.drama_event_links for select to authenticated using(chob_private.can_read_drama(series_id));
create or replace function public.chob_reply_drama(target uuid,response text,previous_reply text) returns jsonb language plpgsql security definer set search_path='' as $$
declare result jsonb;
begin
 if not chob_private.can_review_content() then raise exception '没有回复权限' using errcode='42501';end if;
 if length(btrim(response)) not between 1 and 4000 or response is null then raise exception '回复须为1至4000字';end if;
 update public.drama_submissions set reply=btrim(response) where id=target and reply is not distinct from previous_reply returning jsonb_build_object('id',id,'reply',reply) into result;
 if not found then raise exception '记录已更新或不存在，请刷新后重试';end if;return result;
end $$;
revoke all on function public.chob_reply_drama(uuid,text,text) from public,anon;
grant execute on function public.chob_reply_drama(uuid,text,text) to authenticated;
create or replace function public.chob_save_drama_link(payload jsonb,expected_version integer default 0) returns jsonb language plpgsql security definer set search_path='' as $$
declare sid uuid:=(payload->>'series_id')::uuid; eid uuid:=nullif(payload->>'event_id','')::uuid; lid uuid:=(payload->>'id')::uuid; existing public.drama_event_links; result jsonb;
begin
 if not chob_private.can_write_drama(sid) then raise exception '无权修改此剧集关联' using errcode='42501';end if;
 if eid is not null and not chob_private.can_read_event(eid) then raise exception '关联活动不可见';end if;
 select * into existing from public.drama_event_links where id=lid for update;
 if found then
  if existing.series_id<>sid or existing.version<>expected_version then raise exception '关联已变动，请刷新';end if;
  update public.drama_event_links set event_id=case when payload ? 'event_id' then eid else existing.event_id end,data=payload->'data',version=version+1 where id=lid returning to_jsonb(public.drama_event_links.*) into result;
 else
  if expected_version<>0 then raise exception '关联不存在，请刷新';end if;
  insert into public.drama_event_links(id,series_id,event_id,data) values(lid,sid,eid,payload->'data') returning to_jsonb(public.drama_event_links.*) into result;
 end if;return result;
end $$;
revoke all on function public.chob_save_drama_link(jsonb,integer) from public,anon;
grant execute on function public.chob_save_drama_link(jsonb,integer) to authenticated;
commit;

