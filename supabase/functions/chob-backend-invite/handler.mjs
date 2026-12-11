export function createInviteHandler({userClient,adminClient,origin,redirectTo}) {
 const headers={'Access-Control-Allow-Origin':origin,'Access-Control-Allow-Headers':'authorization, apikey, content-type, x-client-info','Content-Type':'application/json','Vary':'Origin'};
 return async req=>{
  const reply=(status,body)=>new Response(JSON.stringify(body),{status,headers});
  if(req.headers.get('origin')&&req.headers.get('origin')!==origin)return reply(403,{error:'来源不允许'});
  if(req.method==='OPTIONS')return new Response(null,{status:204,headers});
  if(req.method!=='POST')return reply(405,{error:'仅支持POST'});
  const authorization=req.headers.get('authorization');if(!authorization?.startsWith('Bearer '))return reply(401,{error:'请先登录'});
  let invitation;
  try {
   const client=userClient(authorization);const {data:verified,error:authError}=await client.auth.getUser();if(authError||!verified?.user)return reply(401,{error:'登录已失效'});
   if(Number(req.headers.get('content-length')||0)>4096)return reply(413,{error:'请求过大'});
   const body=await req.text();if(body.length>4096)return reply(413,{error:'请求过大'});const payload=JSON.parse(body);
   const {data,error}=await client.rpc('chob_prepare_backend_invite',{invitee_email:payload.email,invitee_role:payload.role});if(error)return reply(403,{error:error.message});invitation=data;
   const admin=adminClient();let sent=await admin.auth.admin.inviteUserByEmail(data.email,{redirectTo});
   if(sent.error&&['email_exists','user_already_exists'].includes(sent.error.code))sent=await admin.auth.resetPasswordForEmail(data.email,{redirectTo});
   if(sent.error){await admin.rpc('chob_finish_backend_invite',{invitation_id:data.id,delivered:false});return reply(502,{error:'邀请邮件未能发送，请稍后重试；尚未授予访问权限。'});}
   const finalized=await admin.rpc('chob_finish_backend_invite',{invitation_id:data.id,delivered:true});if(finalized.error)return reply(503,{error:'邮件已发送，但邀请状态未确认，请联系管理员；尚未授予访问权限。'});
   return reply(200,{id:data.id,expires_at:data.expires_at,sent:true});
  }catch {if(invitation)await adminClient().rpc('chob_finish_backend_invite',{invitation_id:invitation.id,delivered:false}).catch(()=>{});return reply(500,{error:'邀请未完成，请刷新列表核对后重试。'});}
 };
}
