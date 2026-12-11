export const roles={admin:'管理员',official_account:'合作伙伴',company_staff:'伙伴成员',collaborator_fan:'协作编辑'};
export const isBackendAccount=a=>a.role==='admin'||a.backend_approved===true||a.backend_access_requested===true;
export const isPending=a=>a.role!=='admin'&&a.backend_access_requested===true&&!a.backend_approved&&a.backend_review_status==='pending';
export function memberSection(a){return a.role==='admin'||a.backend_approved===true?'members':isPending(a)?'requests':'history';}
export const roleDescription={admin:'可管理内容、审核投稿及调整后台成员权限。',collaborator_fan:'可修改及审核公共活动、事项和剧集；只能删除本人创建的内容，不能查看其他成员或系统记录。',official_account:'可邀请及管理自己名下的伙伴成员，管理本人和团队内容；其他公共内容仅可查看。',company_staff:'可管理本人创建的内容；其他公共内容仅可查看，不能邀请成员或查看成员名单。'};
