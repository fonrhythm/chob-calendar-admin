begin;
create table public.chob_image_issues (
 id uuid primary key default gen_random_uuid(),content_kind text not null check(content_kind in ('event','drama')),content_id uuid not null,
 variant text not null default 'thumb' check(variant in ('thumb','full')),image_url text not null check(length(image_url)<=2048),image_key text not null,error_code text not null check(length(error_code)<=80),
 http_status integer,upstream_status integer,status text not null default 'failed' check(status in ('failed','healthy')),
 first_seen_at timestamptz not null default now(),last_checked_at timestamptz not null default now(),unique(content_kind,content_id,image_key,variant)
);
alter table public.chob_image_issues enable row level security;
revoke all on public.chob_image_issues from public,anon,authenticated;
grant select on public.chob_image_issues to authenticated;
create policy chob_image_admin_read on public.chob_image_issues for select to authenticated using(chob_private.is_admin());
create index on public.chob_image_issues(image_key);
create or replace function public.chob_record_image_result(image_address text,result_code text,observed_status integer,origin_status integer default null,image_variant text default 'thumb') returns void language plpgsql security definer set search_path='' as $$
declare key text;
begin
 if coalesce(auth.role(),'')<>'service_role' then raise exception '仅服务端可记录图片结果' using errcode='42501';end if;
 if image_variant not in ('thumb','full') or image_variant is null then raise exception '图片规格无效';end if;
 if image_address is null or length(image_address)>2048 or image_address!~'^https://' or result_code is null or result_code not in ('healthy','image_origin_http_error','image_origin_not_image','image_too_large','image_origin_unavailable','image_source_not_allowed','image_gateway_http_error') then raise exception '图片结果无效';end if;
 key:=encode(sha256(convert_to(image_address,'UTF8')),'hex');
 if result_code='healthy' then update public.chob_image_issues set status='healthy',error_code='healthy',http_status=200,upstream_status=origin_status,last_checked_at=now() where image_key=key and image_url=image_address and variant=image_variant;return;end if;
 insert into public.chob_image_issues(content_kind,content_id,variant,image_url,image_key,error_code,http_status,upstream_status)
 select kind,id,image_variant,image_address,key,result_code,observed_status,origin_status from (
  select 'event'::text kind,e.id from public.events e where e.status='published' and e.attributes->>'admin_deleted_at' is null and (e.scheduled_publish_at is null or e.scheduled_publish_at<=now()) and coalesce(e.attributes->'picture_urls','[]'::jsonb) @> jsonb_build_array(image_address)
  union all select 'drama',d.id from public.drama_series d where d.state='ready' and (d.data->>'poster'=image_address or case when jsonb_typeof(d.data->'images')='array' then d.data->'images' else '[]'::jsonb end @> jsonb_build_array(image_address))
 ) refs
 on conflict(content_kind,content_id,image_key,variant) do update set error_code=excluded.error_code,http_status=excluded.http_status,upstream_status=excluded.upstream_status,status='failed',last_checked_at=now() where public.chob_image_issues.status<>'failed' or public.chob_image_issues.error_code<>excluded.error_code or public.chob_image_issues.last_checked_at<now()-interval '10 minutes';
end $$;
create or replace function public.chob_list_image_issues() returns jsonb language plpgsql stable security definer set search_path='' as $$
declare result jsonb;
begin
 perform chob_private.require_admin();
 select coalesce(jsonb_agg(to_jsonb(r)),'[]'::jsonb) into result from (
 select i.*,coalesce(e.title,nullif(d.data->>'titleZh',''),nullif(d.data->>'titleEn',''),d.data->>'titleTh','内容已删除') title,
 case when i.content_kind='event' then e.id is not null else d.id is not null end content_exists,
 case when i.content_kind='event' then e.status='published' and e.attributes->>'admin_deleted_at' is null and (e.scheduled_publish_at is null or e.scheduled_publish_at<=now()) else d.state='ready' end public_available,
 case when i.content_kind='event' then coalesce(e.attributes->'picture_urls','[]'::jsonb) @> jsonb_build_array(i.image_url) else d.data->>'poster'=i.image_url or case when jsonb_typeof(d.data->'images')='array' then d.data->'images' else '[]'::jsonb end @> jsonb_build_array(i.image_url) end still_referenced
 from public.chob_image_issues i left join public.events e on i.content_kind='event' and e.id=i.content_id left join public.drama_series d on i.content_kind='drama' and d.id=i.content_id order by i.last_checked_at desc limit 300
 )r;return result;
end $$;
revoke all on function public.chob_list_image_issues() from public,anon;
grant execute on function public.chob_list_image_issues() to authenticated;
revoke all on function public.chob_record_image_result(text,text,integer,integer,text) from public,anon,authenticated;
grant execute on function public.chob_record_image_result(text,text,integer,integer,text) to service_role;
notify pgrst,'reload schema';
commit;
