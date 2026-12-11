export const roleLabels={admin:'管理员',official_account:'合作伙伴',company_staff:'伙伴成员',collaborator_fan:'协作编辑'};
export const canReview=role=>['admin','collaborator_fan'].includes(role);
export const canEdit=role=>Object.hasOwn(roleLabels,role);
export const canInvite=role=>['admin','official_account'].includes(role);
export const canDelete=(row,user)=>user?.role==='admin'||Boolean(row?.created_by&&row.created_by===user?.id);
export const scopeRows=(rows,scope,id,team=[])=>scope==='mine'?rows.filter(r=>r.created_by===id):scope==='public'?rows.filter(r=>r.status==='published'):scope==='team'?rows.filter(r=>[id,...team].includes(r.created_by)):rows;
