export const NOTICE_LABELS={P0:'紧急提醒',P1:'重要变更',P2:'一般提醒',P3:'普通公告'};
export function noticeSettings(n){const s=n?.settings||{};return {managed:false,notice_type:n?.event_id?'event':'public',priority:'P3',event_ids:n?.event_id?[n.event_id]:[],linked_events:[],images:[],sources:n?.source_url?[{name:'消息来源',url:n.source_url}]:[],channels:['web','mini'],popup:false,ticker:true,list:true,alert_revision:1,...s};}
export function activeNotices(rows,channel,now=Date.now()){
 return (rows||[]).filter(n=>{const s=noticeSettings(n),a=s.start_at?Date.parse(s.start_at):-Infinity,b=s.end_at?Date.parse(s.end_at):Infinity;return n.published!==false&&Array.isArray(s.channels)&&s.channels.includes(channel)&&a<=now&&b>now;}).sort((a,b)=>noticeSettings(a).priority.localeCompare(noticeSettings(b).priority)||String(b.created_at||'').localeCompare(String(a.created_at||'')));
}
export const noticeLabel=n=>NOTICE_LABELS[noticeSettings(n).priority]||'普通公告';
export const noticeToken=n=>n.id+':'+noticeSettings(n).alert_revision;
export const popupNotice=(rows,seen)=>rows.find(n=>{const s=noticeSettings(n);return s.managed&&s.popup&&['P0','P1'].includes(s.priority)&&!seen.includes(noticeToken(n));});
export const safeNoticeUrl=v=>{const text=String(v||'').trim();return /^https?:\/\/[^\s/?#@\\<>"']+(?:[/?#][^\s\\<>"']*)?$/i.test(text)?text:''};
