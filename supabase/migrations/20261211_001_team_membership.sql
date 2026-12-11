-- Reviewed as one transaction; existing roles and account IDs remain unchanged.
begin;
create table public.chob_backend_invitations (
 id uuid primary key default gen_random_uuid(), email text not null, invited_by uuid not null references public.users(id),
 target_role text not null check(target_role in ('official_account','company_staff','collaborator_fan')),
 created_at timestamptz not null default now(), expires_at timestamptz not null default now()+interval '7 days',
 sent_at timestamptz, accepted_by uuid references public.users(id), accepted_at timestamptz, revoked_at timestamptz,
 check(email=lower(btrim(email)))
);
create table public.chob_backend_memberships (
 member_id uuid primary key references public.users(id), manager_id uuid not null references public.users(id),
 invitation_id uuid unique not null references public.chob_backend_invitations(id), created_at timestamptz not null default now(),
 check(member_id<>manager_id)
);
alter table public.chob_backend_invitations enable row level security;
alter table public.chob_backend_memberships enable row level security;
revoke all on public.chob_backend_invitations,public.chob_backend_memberships from public,anon,authenticated;
create index on public.chob_backend_memberships(manager_id);
create index on public.chob_backend_invitations(email);
create or replace function chob_private.backend_role() returns text language sql stable security definer set search_path='' as $$
 select role::text from public.users where id=auth.uid() and backend_approved is true and is_active is true and email_verified is true and not chob_private.is_wechat_session()
$$;
create or replace function public.chob_prepare_backend_invite(invitee_email text,invitee_role text) returns jsonb language plpgsql security definer set search_path='' as $$
declare actor_role text:=chob_private.backend_role(); address text:=lower(btrim(invitee_email)); invitation public.chob_backend_invitations;
begin
 if actor_role is null or actor_role not in ('admin','official_account') then raise exception '没有邀请成员权限' using errcode='42501'; end if;
 if invitee_role is null or (actor_role='official_account' and invitee_role<>'company_staff') or invitee_role not in ('official_account','company_staff','collaborator_fan') then raise exception '不能邀请此身份' using errcode='42501';end if;
 if address is null or length(address)>254 or address!~'^[^[:space:]@]+@[^[:space:]@]+[.][^[:space:]@]+$' then raise exception '邮箱格式无效';end if;
 perform pg_advisory_xact_lock(hashtextextended(address,127));
 if exists(select 1 from public.users where lower(email)=address and (id=auth.uid() or role='admin' or backend_approved or backend_access_requested)) then raise exception '该邮箱不能通过此入口邀请，请由管理员核对';end if;
 if exists(select 1 from public.chob_backend_invitations where email=address and revoked_at is null and accepted_at is null and expires_at>now()) then raise exception '该邮箱已有待接受邀请';end if;
 if (select count(*) from public.chob_backend_invitations where invited_by=auth.uid() and created_at>now()-interval '1 hour')>=10 then raise exception '邀请过于频繁，请稍后再试';end if;
 insert into public.chob_backend_invitations(email,invited_by,target_role) values(address,auth.uid(),invitee_role) returning * into invitation;
 return jsonb_build_object('id',invitation.id,'email',invitation.email,'expires_at',invitation.expires_at);
end $$;
create or replace function public.chob_finish_backend_invite(invitation_id uuid,delivered boolean) returns void language plpgsql security definer set search_path='' as $$
begin
 if coalesce(auth.role(),'')<>'service_role' then raise exception '仅服务端可确认发送结果' using errcode='42501';end if;
 update public.chob_backend_invitations set sent_at=case when delivered then now() else null end,revoked_at=case when delivered then null else now() end where id=invitation_id and accepted_at is null and revoked_at is null;
end $$;
create or replace function public.chob_accept_backend_invite() returns boolean language plpgsql security definer set search_path='' as $$
declare invitation public.chob_backend_invitations; address text; current_user_row public.users;
begin
 if auth.uid() is null or chob_private.is_wechat_session() then return false;end if;
 select lower(email) into address from auth.users where id=auth.uid() and email_confirmed_at is not null;
 if address is null then return false;end if;
 select * into invitation from public.chob_backend_invitations where email=address and sent_at is not null and revoked_at is null and accepted_at is null and expires_at>now() order by created_at desc limit 1 for update;
 if not found then return false;end if;
 if not exists(select 1 from public.users where id=invitation.invited_by and backend_approved and is_active and email_verified and role=case when invitation.target_role='company_staff' then role else 'admin' end and role in ('admin','official_account')) then raise exception '邀请人已无邀请权限';end if;
 select * into current_user_row from public.users where id=auth.uid() for update;
 if not found or current_user_row.role='admin' or current_user_row.backend_approved or current_user_row.backend_access_requested or not current_user_row.is_active then raise exception '账号状态已变动，请联系管理员';end if;
 if exists(select 1 from public.chob_backend_memberships where member_id=auth.uid()) then raise exception '账号已有成员归属';end if;
 update public.users set role=invitation.target_role,backend_access_requested=true,backend_approved=true,backend_review_status='approved',updated_at=now() where id=auth.uid();
 insert into public.chob_backend_memberships(member_id,manager_id,invitation_id) values(auth.uid(),invitation.invited_by,invitation.id);
 update public.chob_backend_invitations set accepted_by=auth.uid(),accepted_at=now() where id=invitation.id;
 insert into public.operation_logs(user_id,action,table_name,record_id,new_value) values(auth.uid(),'update','users',auth.uid(),jsonb_build_object('invitation_id',invitation.id,'role',invitation.target_role));
 return true;
end $$;
create or replace function public.chob_list_my_backend_team() returns jsonb language plpgsql stable security definer set search_path='' as $$
declare actor_role text:=chob_private.backend_role();result jsonb;
begin
 if actor_role is null or actor_role not in ('admin','official_account') then raise exception '没有成员管理权限' using errcode='42501';end if;
 select jsonb_build_object('members',coalesce((select jsonb_agg(jsonb_build_object('id',u.id,'email',u.email,'nickname',u.nickname,'role',u.role,'backend_approved',u.backend_approved,'email_verified',u.email_verified,'is_active',u.is_active)) from public.chob_backend_memberships m join public.users u on u.id=m.member_id where m.manager_id=auth.uid()),'[]'::jsonb),'invitations',coalesce((select jsonb_agg(jsonb_build_object('id',i.id,'email',i.email,'role',i.target_role,'expires_at',i.expires_at,'sent',i.sent_at is not null)) from public.chob_backend_invitations i where i.invited_by=auth.uid() and i.accepted_at is null and i.revoked_at is null and i.expires_at>now()),'[]'::jsonb)) into result;
 return result;
end $$;
create or replace function public.chob_manage_my_backend_member(member uuid,allow_access boolean) returns void language plpgsql security definer set search_path='' as $$
declare actor_role text:=chob_private.backend_role();target public.users;
begin
 if actor_role is null or actor_role not in ('admin','official_account') or allow_access is null then raise exception '没有成员管理权限' using errcode='42501';end if;
 select u.* into target from public.users u join public.chob_backend_memberships m on m.member_id=u.id where m.manager_id=auth.uid() and u.id=member for update of u;
 if not found or target.role<>'company_staff' or member=auth.uid() then raise exception '只能管理自己邀请的伙伴成员' using errcode='42501';end if;
 if allow_access and (not target.is_active or not target.email_verified) then raise exception '账号需启用并验证邮箱';end if;
 update public.users set backend_approved=allow_access,backend_review_status=case when allow_access then 'approved' else 'revoked' end,updated_at=now() where id=member;
 insert into public.operation_logs(user_id,action,table_name,record_id,new_value) values(auth.uid(),'update','users',member,jsonb_build_object('backend_approved',allow_access));
end $$;
create or replace function public.chob_revoke_my_backend_invite(invitation uuid) returns void language plpgsql security definer set search_path='' as $$
begin
 if chob_private.backend_role() is null or chob_private.backend_role() not in ('admin','official_account') then raise exception '没有邀请管理权限' using errcode='42501';end if;
 update public.chob_backend_invitations set revoked_at=now() where id=invitation and invited_by=auth.uid() and accepted_at is null and revoked_at is null;
 if not found then raise exception '邀请不存在或不能撤销';end if;
end $$;
revoke all on function public.chob_finish_backend_invite(uuid,boolean) from public,anon,authenticated;
grant execute on function public.chob_finish_backend_invite(uuid,boolean) to service_role;
revoke all on function public.chob_prepare_backend_invite(text,text),public.chob_accept_backend_invite(),public.chob_list_my_backend_team(),public.chob_manage_my_backend_member(uuid,boolean),public.chob_revoke_my_backend_invite(uuid) from public,anon;
grant execute on function public.chob_prepare_backend_invite(text,text),public.chob_accept_backend_invite(),public.chob_list_my_backend_team(),public.chob_manage_my_backend_member(uuid,boolean),public.chob_revoke_my_backend_invite(uuid) to authenticated;
commit;
