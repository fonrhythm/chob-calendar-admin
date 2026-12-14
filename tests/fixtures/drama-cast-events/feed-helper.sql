begin;
create function chob_private.with_drama_cast_display(feed jsonb) returns jsonb language sql stable security definer set search_path='' as $$
 select jsonb_set(feed,'{records}',coalesce((select jsonb_agg(r||case when d.id is not null and jsonb_array_length(coalesce(e.attributes->'drama_cast'->'artist_ids','[]'))>0 then jsonb_build_object('cast_group',jsonb_build_object('series_id',d.id,'title',coalesce(nullif(d.data->>'titleZh',''),nullif(d.data->>'titleEn',''),d.data->>'titleTh'),'artist_ids',e.attributes->'drama_cast'->'artist_ids')) else '{}'::jsonb end) from jsonb_array_elements(feed->'records') r left join public.events e on e.id::text=(case when r->>'kind'='task' then r->>'event_id' else r->>'id' end) left join public.drama_series d on d.id::text=e.attributes->'drama_cast'->>'series_id' and d.state='ready'),'[]'::jsonb));
$$;
revoke all on function chob_private.with_drama_cast_display(jsonb) from public,anon,authenticated;
commit;
