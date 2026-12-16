import {companyActivityFields,companyActivityLabel} from './company-activity.js';
import { selectionTypes } from './artist-selection.js';
import { activityCategory, ACTIVITY_TYPES } from './activity-types.js';
import { normalize, parseCsv } from './artists.js';
import { eventTime, imageUrls, validateEvent } from './event-fields.js';

const aliases = {
  围观情况: 'spectator_status',
  围观状态: 'spectator_status',
  '围观情况(可围观/不可围观/留空)': 'spectator_status',
  spectator_status: 'spectator_status',
  公司整体活动: 'company_event',
  company_event: 'company_event',
  艺人: 'name',
  显示名称: 'name',
  活动日期: 'date',
  活动时间: 'time',
  地点: 'venue',
  城市或线上直播: 'city',
  城市线上直播: 'city',
  开票日期: 'sale_date',
  开票时间: 'sale_time',
  开票结束日期: 'sale_end_date',
  开票结束时间: 'sale_end_time',
  票务链接: 'ticket_url',
  图片链接: 'picture_url',
  图片url: 'picture_url',
  票务类型: 'ticket_type',
  价格: 'price',
  标签: 'tag',
  活动状态: 'status',
  点名: 'roll_call',
  roll_call: 'roll_call',
  行用途: 'row_kind',
  date: 'date',
  日期: 'date',
  time: 'time',
  时间: 'time',
  name: 'name',
  艺人名称: 'name',
  参与艺人: 'name',
  activity: 'activity',
  title: 'activity',
  活动名称: 'activity',
  venue: 'venue',
  场地: 'venue',
  city: 'city',
  城市: 'city',
  company: 'company',
  公司: 'company',
  type: 'type',
  艺人类别: 'type',
  region: 'region',
  地区: 'region',
  thailand: 'thailand',
  category: 'category',
  event_type: 'event_type',
  活动类型: 'event_type',
  participation_condition: 'participation_condition',
  参与方式: 'participation_condition',
  picture_url: 'picture_url',
  picture_urls: 'picture_url',
  活动图片: 'picture_url',
  note: 'note',
  备注: 'note',
  description: 'description',
  参与规则: 'description',
  ticket_url: 'ticket_url',
  ticket_type: 'ticket_type',
  price: 'price',
  tag: 'tag',
  status: 'status',
  sale_date: 'sale_date',
  sale_time: 'sale_time',
  slae_date: 'sale_date',
  sale_end_date: 'sale_end_date',
  sale_end_time: 'sale_end_time',
};
const text = (value) => (value == null ? '' : String(value).trim());
export function importDate(value) {
  if (value instanceof Date && !Number.isNaN(value.valueOf()))
    return value.toISOString().slice(0, 10);
  const match = text(value).match(
    /^(\d{4})[-/.年](\d{1,2})[-/.月](\d{1,2})日?$/,
  );
  if (!match) return '';
  const result = `${match[1]}-${match[2].padStart(2, '0')}-${match[3].padStart(2, '0')}`;
  return !Number.isNaN(Date.parse(result)) &&
    new Date(result).toISOString().slice(0, 10) === result
    ? result
    : '';
}
export function importTime(value) {
  if (value instanceof Date) return value.toISOString().slice(11, 16);
  if (typeof value === 'number' && value >= 0 && value < 1) {
    const minutes = Math.round(value * 1440) % 1440;
    return `${String(Math.floor(minutes / 60)).padStart(2, '0')}:${String(minutes % 60).padStart(2, '0')}`;
  }
  return text(value);
}
export function readImportRows(rows) {
  if (rows.length < 2) throw new Error('文件至少需要表头和一行活动。');
  const headers = rows[0].map(
    (v) => aliases[normalize(v).replace(/[＊*]/g, '').trim()],
  );
  const mapped = headers.filter(Boolean);
  if (new Set(mapped).size !== mapped.length)
    throw new Error('表头含重复含义的字段，请保留一列。');
  for (const required of ['name', 'activity', 'date', 'venue'])
    if (!headers.includes(required)) throw new Error(`缺少必需列：${required}`);
  const data = rows
    .slice(1)
    .map((row, index) => ({ row, index }))
    .filter(
      ({ row }) =>
        row.some((v) => text(v)) &&
        !row.some((v) => text(v) === '以下为示例，请填写完成后删掉'),
    )
    .filter(({ row }) => text(row[headers.indexOf('row_kind')]) !== '示例');
  if (data.length > 200) throw new Error('每次最多导入 200 行，请拆分文件。');
  if (!data.length)
    throw new Error(
      '文件没有待导入的数据。请将示例行的“行用途”改为“导入”，并填入真实内容。',
    );
  return data.map(({ row, index }) => ({
    line: index + 2,
    id: crypto.randomUUID(),
    taskId: crypto.randomUUID(),
    raw: Object.fromEntries(
      headers.flatMap((h, i) => (h ? [[h, row[i] ?? '']] : [])),
    ),
  }));
}
export const csvImportRows = (source) => readImportRows(parseCsv(source));
export function eventFingerprint(e) {
  return [
    (e.attributes?.company_activity?.company?'company:'+normalize(e.attributes.company_activity.company):'') ||
    [...(e.artist_ids || [])].sort().join(',') ||
      normalize((e.attributes?.import_artist_names || []).join('/')),
    activityCategory(e.attributes?.activity_category || e.category || ''),
    normalize(e.location_region),
    normalize(e.location),
    e.date,
  ].join('|');
}
function matchRecord(value, records, keys) {
  const query = normalize(value);
  return records.filter((r) =>
    keys.some((key) => normalize(r[key]) === query && query),
  );
}
export function previewImport(rows, workspace, defaults = {}) {
  const existing = new Set(workspace.events.map(eventFingerprint)),
    seen = new Set();
  return rows.map(({ raw: r, id, taskId, line }) => {
    const problems = [],
      warnings = [],
      artistIds = [],
      selections = [],
      cpIds = [],
      unresolved = [];
    const names = (text(r.company_event)?'':text(r.name))
      .split(/[;；|、/]/)
      .map((s) => s.trim())
      .filter(Boolean);
    if (!names.length&&!text(r.company_event)) {
      unresolved.push('未填写艺人');
      warnings.push('未填写艺人，将保存待匹配草稿');
    }
    for (const name of names) {
      const matches = workspace.artists.filter(
        (a) =>
          !a.deleted_at &&
          [a.name, a.en_name, ...(a.aliases || [])].some(
            (v) => normalize(v) === normalize(name),
          ),
      );
      const pairs = (workspace.pairs || []).filter(
        (a) => !a.deleted_at && normalize(a.cp_name) === normalize(name),
      );
      if (matches.length + pairs.length !== 1) {
        unresolved.push(name);
        warnings.push('待匹配艺人：' + name + '，导入后请在后台匹配');
      } else if (pairs.length) {
        const pair = pairs[0];
        artistIds.push(pair.artist_1_id, pair.artist_2_id);
        cpIds.push(pair.id);
        selections.push('cp:' + pair.id);
      } else {
        artistIds.push(matches[0].id);
        selections.push(matches[0].id);
      }
    }
    const typeValue = text(r.event_type || r.category);
    const types = typeValue
      ? matchRecord(typeValue, workspace.types, ['id', 'name', 'code', 'label'])
      : [];
    const category = activityCategory(types[0]?.name || typeValue);
    const knownCategory =
      ACTIVITY_TYPES.some((t) => t.name === typeValue || t.id === typeValue) ||
      /见面|签售|音乐|品牌|节目|直播|站台|影视|演出|红毯|商务|颁奖|发布会|记者会|其他/.test(
        typeValue,
      );
    if (typeValue && !types.length && !knownCategory)
      problems.push('活动类型无法识别，请使用模板下拉选项');
    const conditionValue = text(
      r.participation_condition || defaults.condition,
    );
    const conditions = matchRecord(conditionValue, workspace.conditions, [
      'code',
      'name',
    ]);
    if (conditions.length !== 1 && conditionValue)
      problems.push(
        '参与方式无法匹配，请留空并在导入窗口选择默认参与方式，或填写后台有效名称',
      );
    if (!conditionValue) problems.push('请在导入窗口选择默认参与方式');
    let region = text(r.region || defaults.region);
    if (!region && text(r.thailand))
      region = ['true', '1', 'yes', '是', '泰国'].includes(
        normalize(r.thailand),
      )
        ? '泰国'
        : ['false', '0', 'no', '否'].includes(normalize(r.thailand))
          ? '其他国家或地区'
          : text(r.thailand);
    const timeText = importTime(r.time);
    const spectatorValue=text(r.spectator_status);
    const spectatorMap={'可围观':'allowed','不可围观':'not_allowed','留空':'','allowed':'allowed','not_allowed':'not_allowed','':''};
    if(!Object.hasOwn(spectatorMap,spectatorValue))problems.push('围观情况请填写可围观、不可围观或留空');
    const event = {
      id,
      title: text(r.activity),
      date: importDate(r.date),
      time: eventTime(timeText),
      location: text(r.venue),
      location_region: text(r.city),
      company:
        [
          ...new Set(
            workspace.artists
              .filter((a) => artistIds.includes(a.id))
              .map((a) => a.company)
              .filter(Boolean),
          ),
        ].join(' / ') || text(r.company),
      artist_ids: [...new Set(artistIds)],
      event_type_id: types[0]?.id || '',
      participation_condition: conditions[0]?.code || '',
      description: text(r.description),
      ticket_url: text(r.ticket_url),
      status: 'draft',
      attributes: {
        spectator_status: spectatorMap[spectatorValue] || '',
        activity_category: category,
        unmatched_import_names: unresolved,
        import_artist_names: names,
        artist_selections: [...new Set(selections)],
        cp_ids: cpIds,
        artist_types: [
          ...new Set([
            ...selectionTypes(workspace.artists, artistIds),
            ...(cpIds.length ? ['CP'] : []),
          ]),
        ],
        roll_call: ['是', 'true', '1', '有'].includes(normalize(r.roll_call)),
        artist_type: text(r.type),
        region,
        time_text: timeText,
        picture_urls: imageUrls(r.picture_url),
        note: text(r.note),
        category: text(r.category),
        ticket_type: text(r.ticket_type),
        price: text(r.price),
        tag: text(r.tag),
        source_status: text(r.status),
      },
    };
    if(text(r.company_event)){try{Object.assign(event,companyActivityFields(r.company_event,event.attributes,workspace.artists));}catch(e){problems.push(e.message);}}
    const tasks = [];
    if (text(r.sale_date)) {
      const start = importDate(r.sale_date),
        end = text(r.sale_end_date) ? importDate(r.sale_end_date) : '';
      if (!start || (text(r.sale_end_date) && !end))
        problems.push('开售日期或开售结束日期无效，需填写完整年月日');
      const startText = importTime(r.sale_time),
        endText = importTime(r.sale_end_time);
      if (
        (startText && !eventTime(startText)) ||
        (endText && !eventTime(endText))
      )
        problems.push('开售时间需填写 HH:mm');
      tasks.push({
        id: taskId,
        title: `${event.title} · 购票`,
        task_type: 'ticketing',
        start_date: start,
        end_date: end,
        start_time: eventTime(startText),
        end_time: eventTime(endText),
        action_url: event.ticket_url,
        description: '',
        status: 'draft',
      });
      if (!end) warnings.push('开票无截止日期，售完即止');
    } else if (
      text(r.sale_time) ||
      text(r.sale_end_date) ||
      text(r.sale_end_time)
    )
      problems.push('有开售时间或结束日期，但缺少 sale_date');
    const validation = validateEvent(event, tasks);
    if (validation) problems.push(validation);
    const key = eventFingerprint(event);
    if (existing.has(key))
      problems.push('数据库中已有相同艺人、类型、地址和日期的活动');
    if (seen.has(key)) problems.push('文件中有重复活动');
    seen.add(key);
    return {
      line,
      event,
      tasks,
      problems: [...new Set(problems)],
      warnings,
      names: text(r.company_event)?companyActivityLabel(r.company_event):names.join(' / '),
    };
  });
}
