export const companyActivityLabel=name=>`${String(name||'').trim()}艺人`;
const companyKey=value=>String(value||'').normalize('NFKC').trim().replace(/\s+/g,' ').toLowerCase();
export function companyActivityFields(name,attributes={},artists=[]){
  const company=String(name||'').trim();
  if(!company||company.length>150)throw Error('请选择或填写有效公司名称（最多150字）');
  const ids=[...new Set(artists.filter(a=>!a.deleted_at&&companyKey(a.company)===companyKey(company)&&a.id&&!a.id.startsWith('cp:')).map(a=>a.id))];
  return {company,artist_ids:ids,attributes:{...attributes,company_activity:{company,attendance:'all'},unmatched_artist:companyActivityLabel(company),unmatched_import_names:[],artist_selections:ids,cp_ids:[],artist_types:[],artist_type:'',drama_cast:null,prefer_activity_name:false,field_states:{...attributes.field_states,artist_ids:'known'}}};
}
