export const roles={admin:'管理员',official_account:'官方账号',company_staff:'公司员工',collaborator_fan:'粉丝协作者'};
export const isBackendAccount=a=>a.role==='admin'||a.backend_approved===true||a.backend_access_requested===true;
export const isPending=a=>a.role!=='admin'&&a.backend_access_requested===true&&!a.backend_approved&&a.backend_review_status==='pending';
export function memberSection(a){return a.role==='admin'||a.backend_approved===true?'members':isPending(a)?'requests':'history';}
export const roleDescription={admin:'可管理内容、审核投稿及调整后台成员权限。',collaborator_fan:'获批后可处理活动与事项；资料写入、审核及成员管理仍受管理员权限限制。',official_account:'官方账号身份；目前尚未开放内容编辑权限。',company_staff:'公司员工身份；目前尚未开放内容编辑权限。'};
