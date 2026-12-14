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
commit;
