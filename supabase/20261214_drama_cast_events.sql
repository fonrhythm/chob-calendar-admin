begin;
create function public.chob_event_drama_cast_options() returns jsonb language plpgsql stable security definer set search_path='' as $$
begin
 if not chob_private.can_edit_events() then raise exception '无权读取演员选项' using errcode='42501';end if;
 return coalesce((select jsonb_agg(jsonb_build_object('id',d.id,'titleZh',d.data->>'titleZh','titleEn',d.data->>'titleEn','titleTh',d.data->>'titleTh','cast',coalesce((select jsonb_agg(jsonb_build_object('artistId',a.id,'name',coalesce(a.name,c->>'name'),'role',c->>'role')) from jsonb_array_elements(coalesce(d.data->'cast','[]')) c left join public.artists a on a.id::text=c->>'artistId' and a.deleted_at is null),'[]'::jsonb))) from public.drama_series d where d.state='ready'),'[]'::jsonb);
end $$;
revoke all on function public.chob_event_drama_cast_options() from public,anon;
grant execute on function public.chob_event_drama_cast_options() to authenticated;
create function chob_private.sync_event_drama_cast() returns trigger language plpgsql security definer set search_path='' as $$
declare meta jsonb:=new.attributes->'drama_cast';sid uuid;members uuid[];d public.drama_series;existing public.drama_event_links;link_data jsonb;
begin
 if meta is null or meta='null'::jsonb or nullif(meta->>'series_id','') is null then
  delete from public.drama_event_links where event_id=new.id and data->>'managed_by'='event_drama_cast';return new;
 end if;
 sid:=(meta->>'series_id')::uuid;
 select * into d from public.drama_series where id=sid;
 if not found or d.state<>'ready' then raise exception '关联剧集不存在或已归档';end if;
 select coalesce(array_agg(distinct x::uuid),'{}') into members from jsonb_array_elements_text(meta->'artist_ids') x;
 if cardinality(members)=0 or not members<@new.artist_ids then raise exception '请至少勾选一位实际出席演员';end if;
 if exists(select 1 from unnest(members) m where not exists(select 1 from jsonb_array_elements(coalesce(d.data->'cast','[]')) c join public.artists a on a.id::text=c->>'artistId' where a.id=m and a.deleted_at is null)) then raise exception '出席演员不在当前剧集演员表中，请重新选择';end if;
 delete from public.drama_event_links where event_id=new.id and data->>'managed_by'='event_drama_cast' and series_id<>sid;
 select * into existing from public.drama_event_links where event_id=new.id and series_id=sid order by id limit 1 for update;
 link_data:=jsonb_build_object('name',new.title,'date',new.date,'time',new.time,'location',new.location,'type',coalesce(new.attributes->>'activity_category','活动'),'region',new.attributes->>'region','images',coalesce(new.attributes->'picture_urls','[]'::jsonb),'dramaId',sid,'eventId',new.id,'attendingArtistIds',to_jsonb(members));
 if existing.id is not null then
  update public.drama_event_links set data=coalesce(data,'{}')||link_data,version=version+1 where id=existing.id;
 else
  insert into public.drama_event_links(id,series_id,event_id,data) values(gen_random_uuid(),sid,new.id,link_data||jsonb_build_object('managed_by','event_drama_cast'));
 end if;
 return new;
end $$;
revoke all on function chob_private.sync_event_drama_cast() from public,anon,authenticated;
create trigger chob_sync_event_drama_cast after insert or update of attributes,title,date,time,location,artist_ids on public.events for each row execute function chob_private.sync_event_drama_cast();
create function chob_cache.bump_cast_feed() returns trigger language plpgsql security definer set search_path='' as $$
declare sid text;
begin
 if TG_OP='TRUNCATE' then
  if exists(select 1 from public.events e where e.status='published' and e.attributes->'drama_cast'->>'series_id' is not null) then update chob_cache.versions set revision=revision+1 where kind='feed';end if;return null;
 end if;
 if TG_OP='UPDATE' and old.state is not distinct from new.state and old.data->>'titleZh' is not distinct from new.data->>'titleZh' and old.data->>'titleEn' is not distinct from new.data->>'titleEn' and old.data->>'titleTh' is not distinct from new.data->>'titleTh' then return null;end if;
 sid:=case when TG_OP='DELETE' then old.id::text else new.id::text end;
 if exists(select 1 from public.events e where e.status='published' and e.attributes->>'admin_deleted_at' is null and e.attributes->'drama_cast'->>'series_id'=sid) then update chob_cache.versions set revision=revision+1 where kind='feed';end if;return null;
end $$;
revoke all on function chob_cache.bump_cast_feed() from public,anon,authenticated;
create trigger chob_cast_feed_version after insert or update or delete on public.drama_series for each row execute function chob_cache.bump_cast_feed();
create trigger chob_cast_feed_truncate after truncate on public.drama_series for each statement execute function chob_cache.bump_cast_feed();
alter table public.drama_series enable always trigger chob_cast_feed_version;
alter table public.drama_series enable always trigger chob_cast_feed_truncate;

create function chob_private.with_drama_cast_display(feed jsonb) returns jsonb language sql stable security definer set search_path='' as $$
 select jsonb_set(feed,'{records}',coalesce((select jsonb_agg(r||case when d.id is not null and jsonb_array_length(coalesce(e.attributes->'drama_cast'->'artist_ids','[]'))>0 then jsonb_build_object('cast_group',jsonb_build_object('series_id',d.id,'title',coalesce(nullif(d.data->>'titleZh',''),nullif(d.data->>'titleEn',''),d.data->>'titleTh'),'artist_ids',e.attributes->'drama_cast'->'artist_ids')) else '{}'::jsonb end) from jsonb_array_elements(feed->'records') r left join public.events e on e.id::text=(case when r->>'kind'='task' then r->>'event_id' else r->>'id' end) left join public.drama_series d on d.id::text=e.attributes->'drama_cast'->>'series_id' and d.state='ready'),'[]'::jsonb));
$$;
revoke all on function chob_private.with_drama_cast_display(jsonb) from public,anon,authenticated;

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
update chob_cache.versions set revision=revision+1 where kind in ('feed','drama');
notify pgrst,'reload schema';
commit;
