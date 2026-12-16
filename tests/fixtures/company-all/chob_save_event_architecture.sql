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

