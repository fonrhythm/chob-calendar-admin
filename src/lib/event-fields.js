import {companyActivityLabel} from './company-activity.js';
import { matchesArtistTypes, normalizeSearch } from './artistFilters.js';
import { displayArtistName } from './artists.js';
import { activityCategory } from './activity-types.js';
import { safeWebUrl, validateTasks } from './tasks.js';
import { bangkokDate } from './tasks.js';
export const recordLabel = (item) =>
  item?.name || item?.label || item?.code || item?.id || '';
export const imageUrls = (value) => [
  ...new Set(
    (Array.isArray(value) ? value : String(value || '').split(/\r?\n|[;；]/))
      .map((x) => String(x).trim())
      .filter(Boolean),
  ),
];
export const eventArtistNames = (event, artists) => {
  if(event.attributes?.company_activity?.company)return companyActivityLabel(event.attributes.company_activity.company);
  const cast=event.attributes?.drama_cast;
  const grouped=new Set(cast?.series_id?cast.artist_ids||[]:[]);
  const names=(event.artist_ids||[]).filter(id=>!grouped.has(id)).map(id=>displayArtistName(artists.find(a=>a.id===id))||'未知艺人');
  if(grouped.size&&cast.title)names.unshift('《'+cast.title+'》剧组演员');
  return names.join(' / ');
};
export function validateEvent(event, tasks = []) {
  if (!event.title?.trim()) return '请填写活动名称。';
  if (
    (!event.date && !['tba','missing'].includes(event.attributes?.field_states?.date)) ||
    (event.date && (!/^\d{4}-\d{2}-\d{2}$/.test(event.date) ||
    Number.isNaN(Date.parse(event.date)) ||
    new Date(event.date).toISOString().slice(0, 10) !== event.date))
  )
    return '请填写有效的活动日期。';
  const end = event.attributes?.end_date;
  if (end && (!/^\d{4}-\d{2}-\d{2}$/.test(end) || Number.isNaN(Date.parse(end)) || new Date(end).toISOString().slice(0,10) !== end || end < event.date)) return '结束日期必须有效，且不能早于开始日期。';
  if (event.status === 'published' && !event.date && event.attributes?.field_states?.date !== 'tba') return '缺失日期只能存草稿。';
  if (!event.location?.trim() && !['tba','missing'].includes(event.attributes?.field_states?.location)) return '请填写场地；线上活动可填写直播平台。';
  if (
    event.status === 'published' &&
    event.attributes?.unmatched_import_names?.length
  )
    return '请先完成待匹配艺人，再发布。';
  if (
    !event.artist_ids?.length &&
    !(event.attributes?.company_activity?.attendance==='all' && String(event.attributes.company_activity.company||'').trim()) &&
    !(event.attributes?.field_states?.artist_ids === "tba" || (event.status === "draft" && event.attributes?.field_states?.artist_ids === "missing")) &&
    !(
      event.status === 'draft' &&
      event.attributes?.unmatched_import_names?.length
    )
  )
    return '请至少选择一位参与艺人。';
  if (!event.attributes?.region?.trim()) return '请选择地区。';
  if (!event.location_region?.trim()) return '请填写城市或线上直播。';
  if (!event.participation_condition) return '请选择参与方式。';
  if (!safeWebUrl(event.ticket_url))
    return '票务链接必须是完整的 http:// 或 https:// 地址。';
  const pictures = imageUrls(event.attributes?.picture_urls);
  if (pictures.length > 9) return '活动图片最多 9 张。';
  if (pictures.some((url) => !safeWebUrl(url)))
    return '图片链接必须是完整的 http:// 或 https:// 地址。';
  return validateTasks(tasks);
}
export function eventTime(value) {
  const match = String(value || '')
    .trim()
    .match(/^(\d{1,2}):(\d{2})(?::(\d{2}))?(?:\s*[-–—~～]\s*\d{1,2}:\d{2})?$/);
  if (!match || +match[1] > 23 || +match[2] > 59 || +(match[3] || 0) > 59)
    return null;
  return `${match[1].padStart(2, '0')}:${match[2]}:${match[3] || '00'}`;
}
export function filterSortEvents(events, artists, types, filters) {
  const {
    search = '',
    status = '',
    company = '',
    type = '',
    artistType = '',
    sort = 'today-first',
    pairs = [],
  } = filters;
  const list = events.filter(
    (e) =>
      (!status || (status === 'past' ? Boolean(e.date) && e.date < bangkokDate() : e.status === status)) &&
      (!company || normalizeSearch(e.company) === normalizeSearch(company)) &&
      (!type ||
        e.event_type_id === type ||
        activityCategory(
          e.attributes?.activity_category ||
            recordLabel(types.find((t) => t.id === e.event_type_id)),
        ) === type) &&
      (!artistType || matchesArtistTypes(e, artists, [artistType])) &&
      normalizeSearch(`${eventArtistNames(e, artists)} ${(e.artist_ids||[]).map(id=>displayArtistName(artists.find(a=>a.id===id))).join(" ")} ${pairs.filter(p => !p.deleted_at && ((e.attributes?.cp_ids || []).includes(p.id) || (e.artist_ids || []).includes(p.artist_1_id) && (e.artist_ids || []).includes(p.artist_2_id))).map(p => p.cp_name).join(' ')} ${e.title} ${e.location || ''} ${e.company || ''}`)
        .includes(normalizeSearch(search)),
  );
  if (sort === 'today-first') {
    const today = bangkokDate();
    return list.sort((a, b) => {
      const aDate = String(a.date || '');
      const bDate = String(b.date || '');
      if (!aDate || !bDate) {
        if (Boolean(aDate) !== Boolean(bDate)) return aDate ? -1 : 1;
        return String(a.id).localeCompare(String(b.id));
      }
      const aPast = aDate < today;
      const bPast = bDate < today;
      if (aPast !== bPast) return aPast ? 1 : -1;
      return aPast ? bDate.localeCompare(aDate) : aDate.localeCompare(bDate);
    });
  }
  const [field, direction] = sort.split('-'),
    sign = direction === 'desc' ? -1 : 1;
  const key = (e) =>
    field === 'artist'
      ? eventArtistNames(e, artists)
      : field === 'type'
        ? recordLabel(types.find((t) => t.id === e.event_type_id))
        : field === 'date'
          ? e.date ? `${e.date} ${e.time || ''}` : ''
          : e[field] || '';
  return list.sort((a, b) => {
    const av = key(a).trim(),
      bv = key(b).trim();
    if (!av !== !bv) return av ? -1 : 1;
    return (
      sign * av.localeCompare(bv, 'zh-CN', { numeric: true }) ||
      String(a.id).localeCompare(String(b.id))
    );
  });
}
