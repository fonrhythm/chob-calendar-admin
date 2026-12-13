begin;
create function public.chob_artist_dependencies(artist_id uuid) returns jsonb language plpgsql security definer set search_path='' as $$
begin
 perform chob_private.require_admin();
 return jsonb_build_object(
 'events',coalesce((select jsonb_agg(jsonb_build_object('id',id,'title',title,'date',date,'status',status) order by date desc nulls last) from public.events where artist_id=any(artist_ids)),'[]'::jsonb),
 'tasks',coalesce((select jsonb_agg(jsonb_build_object('id',id,'title',title,'date',start_date,'status',status)) from public.tasks where artist_id=any(related_artist_ids)),'[]'::jsonb),
 'pairs',coalesce((select jsonb_agg(jsonb_build_object('id',id,'title',cp_name)) from public.cp_pairs where artist_id in(artist_1_id,artist_2_id) and deleted_at is null),'[]'::jsonb),
 'groups',coalesce((select jsonb_agg(jsonb_build_object('id',id,'title',name)) from public.artists where artist_id=any(group_member_ids) and deleted_at is null),'[]'::jsonb),
 'dramas',coalesce((select jsonb_agg(jsonb_build_object('id',d.id,'title',coalesce(d.data->>'titleZh',d.data->>'titleEn','未命名剧集'))) from public.drama_cast c join public.drama_series d on d.id=c.series_id where c.artist_id=chob_artist_dependencies.artist_id),'[]'::jsonb));
end $$;
create function public.chob_transfer_artist_content(source_id uuid,target_id uuid,delete_after boolean default false) returns jsonb language plpgsql security definer set search_path='' as $$
declare ec integer;tc integer;deps jsonb;
begin
 perform chob_private.require_admin();
 if source_id is null or target_id is null or source_id=target_id then raise exception '请选择另一位艺人';end if;
 perform 1 from public.artists where id in(source_id,target_id) order by id for update;
 if (select count(*) from public.artists where id in(source_id,target_id) and deleted_at is null and coalesce(group_kind,'')='')<>2 then raise exception '源艺人与目标艺人必须存在且未删除，不能选择组合';end if;
 deps:=public.chob_artist_dependencies(source_id);
 if delete_after and (jsonb_array_length(deps->'pairs')+jsonb_array_length(deps->'groups')+jsonb_array_length(deps->'dramas')>0) then raise exception '请先人工处理CP、组合或剧集关系；也可仅转移活动与事项，暂不删除艺人';end if;
 update public.events e set artist_ids=array(select v from unnest(array_replace(e.artist_ids,source_id,target_id)) with ordinality x(v,n) group by v order by min(n)),updated_at=clock_timestamp() where source_id=any(e.artist_ids);get diagnostics ec=row_count;
 update public.tasks t set related_artist_ids=array(select v from unnest(array_replace(t.related_artist_ids,source_id,target_id)) with ordinality x(v,n) group by v order by min(n)),updated_at=clock_timestamp() where source_id=any(t.related_artist_ids);get diagnostics tc=row_count;
 if delete_after then perform public.chob_set_deleted('artists',source_id,true);end if;
 return jsonb_build_object('events',ec,'tasks',tc,'deleted',delete_after);
end $$;
revoke all on function public.chob_artist_dependencies(uuid),public.chob_transfer_artist_content(uuid,uuid,boolean) from public,anon;
grant execute on function public.chob_artist_dependencies(uuid),public.chob_transfer_artist_content(uuid,uuid,boolean) to authenticated;
notify pgrst,'reload schema';
commit;
