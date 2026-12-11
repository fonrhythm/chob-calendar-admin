begin;
create or replace function chob_private.team_owns(creator uuid) returns boolean language sql stable security definer set search_path='' as $$
 select creator=auth.uid() or (chob_private.backend_role()='official_account' and exists(select 1 from public.chob_backend_memberships where manager_id=auth.uid() and member_id=creator))
$$;
create or replace function chob_private.can_review_content() returns boolean language sql stable security definer set search_path='' as $$select coalesce(chob_private.backend_role() in ('admin','collaborator_fan'),false)$$;
create or replace function chob_private.can_read_event(target uuid) returns boolean language sql stable security definer set search_path='' as $$
 select chob_private.is_admin() or (chob_private.backend_role() is not null and exists(select 1 from public.events e where e.id=target and (chob_private.team_owns(e.created_by) or (e.status='published' and e.attributes->>'admin_deleted_at' is null) or (chob_private.can_review_content() and exists(select 1 from public.chob_submission_reviews s where s.event_id=e.id)))))
$$;
create or replace function chob_private.can_write_event(target uuid) returns boolean language sql stable security definer set search_path='' as $$
 select chob_private.is_admin() or (chob_private.backend_role() is not null and exists(select 1 from public.events e where e.id=target and (chob_private.team_owns(e.created_by) or (chob_private.backend_role()='collaborator_fan' and ((e.status='published' and e.attributes->>'admin_deleted_at' is null) or exists(select 1 from public.chob_submission_reviews s where s.event_id=e.id))))))
$$;
create or replace function chob_private.can_read_drama(target uuid) returns boolean language sql stable security definer set search_path='' as $$
 select chob_private.is_admin() or (chob_private.backend_role() is not null and exists(select 1 from public.drama_series s where s.id=target and (s.state='ready' or chob_private.team_owns(s.created_by))))
$$;
create or replace function chob_private.can_write_drama(target uuid) returns boolean language sql stable security definer set search_path='' as $$
 select chob_private.is_admin() or (chob_private.backend_role() is not null and exists(select 1 from public.drama_series s where s.id=target and (chob_private.team_owns(s.created_by) or (chob_private.backend_role()='collaborator_fan' and s.state='ready'))))
$$;
create or replace function chob_private.scope_content_write() returns trigger language plpgsql security definer set search_path='' as $$
declare creator uuid; target uuid; allowed boolean; deleting boolean;
begin
 if auth.uid() is null then
  if session_user in ('postgres','supabase_admin') or auth.role()='service_role' then if tg_op='DELETE' then return old;else return new;end if;end if;
  raise exception '需要有效登录' using errcode='42501';
 end if;
 if chob_private.is_admin() then if tg_op='DELETE' then return old;else return new;end if;end if;
 -- Ordinary users retain only the existing moderated draft-submission path.
 if chob_private.backend_role() is null and chob_private.active_member() then
  if tg_table_name='events' and tg_op='INSERT' and new.status='draft' then new.created_by:=auth.uid();return new;end if;
  if tg_table_name='tasks' and tg_op<>'DELETE' and new.status='draft' and exists(select 1 from public.events e where e.id=new.event_id and e.created_by=auth.uid() and e.status='draft') then
   if tg_op='INSERT' then new.created_by:=auth.uid();return new;end if;
   if new.event_id=old.event_id and old.created_by=auth.uid() and new.created_by=old.created_by then return new;end if;
  end if;
 end if;
 if chob_private.backend_role() is null then raise exception '没有内容管理权限' using errcode='42501';end if;
 if tg_table_name='tasks' then
  target:=case when tg_op='DELETE' then old.event_id else new.event_id end;
  if tg_op='UPDATE' and (new.event_id is distinct from old.event_id or new.created_by is distinct from old.created_by) then raise exception '不能更改事项归属' using errcode='42501';end if;
  if tg_op='INSERT' then new.created_by:=auth.uid();end if;
  if not chob_private.can_write_event(target) then raise exception '无权修改此事项' using errcode='42501';end if;
  if tg_op='DELETE' and old.created_by is distinct from auth.uid() then raise exception '不能删除公共事项' using errcode='42501';end if;
 elsif tg_table_name='events' then
  if tg_op='INSERT' then new.created_by:=auth.uid();return new;end if;
  if tg_op='UPDATE' and new.created_by is distinct from old.created_by then raise exception '不能更改活动归属' using errcode='42501';end if;
  deleting:=tg_op='DELETE';
  if tg_op='UPDATE' then deleting:=(old.attributes->>'admin_deleted_at' is null and new.attributes->>'admin_deleted_at' is not null) or (old.status<>'withdrawn' and new.status='withdrawn');end if;
  if not chob_private.can_write_event(old.id) or (deleting and old.created_by is distinct from auth.uid()) then raise exception '无权修改或删除公共活动' using errcode='42501';end if;
 elsif tg_table_name='drama_series' then
  if tg_op='INSERT' then new.created_by:=auth.uid();return new;end if;
  if tg_op='UPDATE' and new.created_by is distinct from old.created_by then raise exception '不能更改剧集归属' using errcode='42501';end if;
  deleting:=tg_op='DELETE';if tg_op='UPDATE' then deleting:=new.state='archived' and old.state<>'archived';end if;
  if not chob_private.can_write_drama(old.id) or (deleting and old.created_by is distinct from auth.uid()) then raise exception '无权修改或删除公共剧集' using errcode='42501';end if;
 end if;
 if tg_op='DELETE' then return old;else return new;end if;
end $$;
create trigger chob_content_scope before insert or update or delete on public.events for each row execute function chob_private.scope_content_write();
create trigger chob_content_scope before insert or update or delete on public.tasks for each row execute function chob_private.scope_content_write();
create trigger chob_content_scope before insert or update or delete on public.drama_series for each row execute function chob_private.scope_content_write();
create or replace function chob_private.web_can_edit_events() returns boolean language sql stable security definer set search_path='' as $$select coalesce(chob_private.backend_role() in ('admin','official_account','company_staff','collaborator_fan'),false)$$;
drop policy chob_editor_events_read on public.events;
create policy chob_editor_events_read on public.events for select to authenticated using(chob_private.can_read_event(id));
drop policy chob_editor_tasks_read on public.tasks;
create policy chob_editor_tasks_read on public.tasks for select to authenticated using(chob_private.can_read_event(event_id));
create policy chob_team_drama_read on public.drama_series for select to authenticated using(chob_private.can_read_drama(id));
create policy chob_team_drama_insert on public.drama_series for insert to authenticated with check(chob_private.backend_role() is not null and created_by=auth.uid());
create policy chob_team_drama_update on public.drama_series for update to authenticated using(chob_private.can_write_drama(id)) with check(chob_private.can_write_drama(id));
create policy chob_team_drama_delete on public.drama_series for delete to authenticated using(chob_private.backend_role() is not null and chob_private.team_owns(created_by));
create policy chob_team_drafts on public.drama_drafts for all to authenticated using(chob_private.backend_role() is not null and owner_id=auth.uid()) with check(chob_private.backend_role() is not null and owner_id=auth.uid());
create policy chob_team_platform_read on public.drama_platforms for select to authenticated using(chob_private.backend_role() is not null);
create policy chob_team_review_drama_read on public.drama_submissions for select to authenticated using(chob_private.can_review_content());
create policy chob_team_review_event_read on public.chob_submission_reviews for select to authenticated using(chob_private.can_review_content());
commit;
