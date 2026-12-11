CREATE OR REPLACE FUNCTION public.chob_manage_events(event_ids uuid[], operation text)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  requested integer;
  matched integer;
BEGIN
  IF NOT chob_private.can_edit_events() THEN
    RAISE EXCEPTION '仅管理员可以管理活动。' USING ERRCODE='42501';
  END IF;
  requested := coalesce(cardinality(event_ids),0);
  IF requested NOT BETWEEN 1 AND 200 OR requested <> (SELECT count(DISTINCT id) FROM unnest(event_ids) AS id) THEN
    RAISE EXCEPTION '请选择 1–200 个不同的活动。';
  END IF;
  IF operation NOT IN ('delete','publish') THEN RAISE EXCEPTION '不支持此操作。'; END IF;
  PERFORM pg_advisory_xact_lock(hashtext('chob_event_batch_import'));
  SELECT count(*) INTO matched FROM public.events WHERE id = ANY(event_ids) AND attributes->>'admin_deleted_at' IS NULL;
  IF matched <> requested THEN RAISE EXCEPTION '活动已变动，请刷新后重试。'; END IF;
  IF operation = 'publish' THEN
    IF EXISTS(SELECT 1 FROM public.events WHERE id = ANY(event_ids)
      AND (coalesce(jsonb_array_length(coalesce(attributes->'unmatched_import_names','[]'::jsonb)),0) > 0 OR coalesce(cardinality(artist_ids),0)=0)) THEN
      RAISE EXCEPTION '所选活动存在待匹配艺人，不能发布。';
    END IF;
    UPDATE public.events SET status='published', scheduled_publish_at=NULL, updated_at=clock_timestamp() AT TIME ZONE 'UTC' WHERE id = ANY(event_ids);
    UPDATE public.tasks SET status='published', updated_at=clock_timestamp() AT TIME ZONE 'UTC' WHERE event_id = ANY(event_ids) AND status='draft';
  ELSE
    UPDATE public.events SET status='withdrawn', scheduled_publish_at=NULL,
      attributes=coalesce(attributes,'{}'::jsonb)||jsonb_build_object('admin_deleted_at',clock_timestamp()),
      updated_at=clock_timestamp() AT TIME ZONE 'UTC' WHERE id = ANY(event_ids);
    UPDATE public.tasks SET status='withdrawn', updated_at=clock_timestamp() AT TIME ZONE 'UTC' WHERE event_id = ANY(event_ids);
  END IF;
  RETURN requested;
END;
$function$
;
CREATE OR REPLACE FUNCTION public.chob_restore_events(event_ids uuid[])
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE total integer;
BEGIN
  IF NOT chob_private.can_edit_events() THEN RAISE EXCEPTION '仅活动编辑可操作' USING ERRCODE='42501'; END IF;
  total:=coalesce(cardinality(event_ids),0);
  IF total NOT BETWEEN 1 AND 200 OR total<>(SELECT count(DISTINCT id) FROM unnest(event_ids) id) THEN RAISE EXCEPTION '请选择1至200个不同活动'; END IF;
  PERFORM pg_advisory_xact_lock(hashtext('chob_event_batch_import'));
  PERFORM 1 FROM public.events WHERE id=ANY(event_ids) ORDER BY id FOR UPDATE;
  IF (SELECT count(*) FROM public.events WHERE id=ANY(event_ids) AND attributes->>'admin_deleted_at' IS NOT NULL AND trash_expires_at>clock_timestamp())<>total THEN
    RAISE EXCEPTION '活动已过期或已变动，请刷新回收站';
  END IF;
  PERFORM set_config('chob.restoring_event','yes',true);
  UPDATE public.events SET status='draft',scheduled_publish_at=NULL,attributes=attributes-'admin_deleted_at',updated_at=clock_timestamp() AT TIME ZONE 'UTC' WHERE id=ANY(event_ids);
  PERFORM set_config('chob.restoring_event','',true);
  UPDATE public.tasks SET status='draft',updated_at=clock_timestamp() AT TIME ZONE 'UTC' WHERE event_id=ANY(event_ids);
  RETURN total;
END $function$
;
