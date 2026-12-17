<script setup>
import {useAuthStore} from '@/stores/authStore';
import {canDelete,scopeRows} from '@/lib/access';
const accessAuth=useAuthStore(),contentScope=ref(accessAuth.userProfile?.role==='admin'?'all':'mine'),teamIds=ref([]);onMounted(async()=>{if(accessAuth.userProfile?.role==='official_account'){const {data}=await supabase.rpc('chob_list_my_backend_team');teamIds.value=(data?.members||[]).map(m=>m.id);}});const actor=computed(()=>({...accessAuth.userProfile,id:accessAuth.user?.id}));watch(()=>accessAuth.userProfile?.role,role=>{contentScope.value=role==='admin'?'all':'mine';});
import {readActionRows,patchActionWorkspace} from '@/lib/action-refresh.js';
import EventCompareCard from '@/components/EventCompareCard.vue';import {trashRows,recoverable} from '@/lib/trash-display.js';
const trashQuery=ref(''),trashSort=ref('deleted-desc'),trashMode=ref('recoverable');const trashCompany=ref(''),trashType=ref(''),trashArtistType=ref('');const trashLimit=ref(40);
const trashVisible=computed(()=>trashRows(deletedEvents.value,workspace.value,{query:trashQuery.value,sort:trashSort.value,mode:trashMode.value,company:trashCompany.value,type:trashType.value,artistType:trashArtistType.value},currentTime.value));
const recoverableCount=computed(()=>deletedEvents.value.filter(e=>recoverable(e,currentTime.value)).length);
watch([trashQuery,trashSort,trashMode,trashCompany,trashType,trashArtistType],()=>trashLimit.value=40);

import {selectPage,publicationIssues} from '@/lib/bulk-publish.js';
import {feedRegion} from '@/lib/feed-region.js';
const diagnosticOpen=ref(false);
const dataProblems=computed(()=>{
 const issues=[];
 const validDate=v=>typeof v==='string' && /^\d{4}-\d{2}-\d{2}$/.test(v.slice(0,10)) && Number.isFinite(Date.parse(v.slice(0,10))) && new Date(v.slice(0,10)).toISOString().slice(0,10)===v.slice(0,10);
 for(const event of workspace.value.events){
  const add=(field,value,reason)=>issues.push({event,field,value:String(value||'未填写'),reason});
  if(!event.title?.trim())add('活动名称',event.title,'名称不能为空');
  if(!validDate(event.date))add('活动日期',event.date,'请填写有效日期');
  const end=event.attributes?.end_date;
  if(end&&(!validDate(end)||end<event.date))add('结束日期',end,'结束日期无效或早于开始日期');
  const region=event.attributes?.region||event.location_region;
  if(!['thailand','china','oversea'].includes(feedRegion(region)))add('地区',region,'前端无法识别，请在编辑中选择泰国或海外');
  for(const task of workspace.value.tasks.filter(t=>t.event_id===event.id&&t.status==='published')){
   if(!validDate(task.start_date))add('事项开始日期',task.start_date,'已发布事项缺少有效日期，请在活动的事项区修改');
   if(task.end_date&&(!validDate(task.end_date)||task.end_date<task.start_date))add('事项结束日期',task.end_date,'事项结束日期无效或早于开始日期');
  }
 }
 return issues;
});
import {scopeEventWorkspace} from '@/lib/submission-events.js';
onMounted(()=>{if(route.name==='SubmissionEvents'&&actor.value.role==='admin')contentScope.value='submitted';});
watch(()=>route.name,name=>{if(name==='SubmissionEvents'&&actor.value.role==='admin')contentScope.value='submitted';});
import {copyEvent} from '@/lib/copy-event.js';
const copying=ref(false);
import { eventArtistTypeKeys, artistTypeLabels } from '@/lib/artistFilters';
import { supabase } from '@/config/supabase';
import { allRows, rpc } from '@/lib/api';
import { findSimilarEvents,createSimilarityFinder } from '@/lib/event-similarity';
import { ACTIVITY_TYPES } from '@/lib/activity-types';
import { computed, onMounted, onUnmounted, ref, watch } from 'vue';
import TaskCompletionControl from '@/components/TaskCompletionControl.vue';
import { taskCompletion, completionLabel } from '@/lib/taskCompletion.js';
import { completionValue, completionRequest } from '@/lib/task-completion-actions.js';
import { useRoute, useRouter } from 'vue-router';
import { loadEventWorkspace, EVENT_STATUSES, manageEvents } from '@/lib/events';
import {
  bangkokDate,
  compareTasks,
  taskCategory,
  TASK_TYPES,
  taskActiveOn,
  taskLabel,
} from '@/lib/tasks';
import EventFormModal from '@/components/EventFormModal.vue';
import MonthlyImportModal from '@/components/MonthlyImportModal.vue';
const monthlyOpen=ref(false),repairBusy=ref(false);
import {facebookImage} from '@/lib/event-images';
import {saveEventWithTasks} from '@/lib/events';
const facebookImageEvents=computed(()=>workspace.value.events.filter(e=>(e.attributes?.picture_urls||[]).some(facebookImage)));
async function repairImages(){if(repairBusy.value)return;repairBusy.value=true;error.value='';let savedCount=0;const failed=[];try{
 const current=await loadEventWorkspace();
 const targets=current.events.filter(e=>Boolean(e.user_submitted)===(null)).filter(e=>(e.attributes?.picture_urls||[]).some(facebookImage)).slice(0,20);
 for(const event of targets){try{await saveEventWithTasks(event,current.tasks.filter(t=>t.event_id===event.id));savedCount++;}catch(e){failed.push(event.title+'：'+e.message);}}
 await load();notice.value='已转存 '+savedCount+' 场活动的 FB 图片。每次最多处理 20 场，可继续处理剩余图片。';if(failed.length)error.value=failed.join('；');
 }catch(e){error.value=e.message;}finally{repairBusy.value=false;}}

import {
  eventArtistNames,
  filterSortEvents,
  recordLabel,
} from '@/lib/event-fields';
const route = useRoute(),
  router = useRouter();
const workspace = ref({
  events: [],
  tasks: [],
  artists: [],
  types: [],
  conditions: [],
});
const loading = ref(true),
  error = ref(''),
  notice = ref(''),
  ready = ref(false),
  modal = ref(false),
  editing = ref(null);
const company = ref(''),
  eventType = ref(''),
  artistType = ref(''),
  sort = ref('today-first');
const trashOpen = ref(false);
const deletedEvents = computed(() => workspace.value.deletedEvents || []);
const trashDate = value => value ? new Date(value).toLocaleString('zh-CN', { hour12: false }) : '等待安排';
const selected = ref([]), actionBusy = ref(false);
const selectable = computed(() => visible.value.map((event) => event.id));
function toggleAll(e) {
  selected.value = selectPage(selected.value,selectable.value,e.target.checked);
}
const publishProblems=ref([]),publishProblemsOpen=ref(false);
function unselectProblems(){const ids=new Set(publishProblems.value.map(p=>p.id));selected.value=selected.value.filter(id=>!ids.has(id));}
function fixPublishProblem(id){const event=workspace.value.events.find(e=>e.id===id);if(event){publishProblemsOpen.value=false;edit(event);}}
async function deletePublishProblem(id){await runAction([id],'delete');publishProblems.value=publishProblems.value.filter(p=>workspace.value.events.some(e=>e.id===p.id));}
const seriesOpen = ref(false), seriesRoot = ref('');
const seriesSelection = computed(() => workspace.value.events.filter(e => selected.value.includes(e.id)).sort((a,b) => String(a.date).localeCompare(String(b.date)) || String(a.time || '').localeCompare(String(b.time || '')) || a.id.localeCompare(b.id)));
function openSeries() {
  if (seriesSelection.value.length < 2) return;
  seriesRoot.value = seriesSelection.value[0].id;
  seriesOpen.value = true;
}
async function saveSeries() {
  if (actionBusy.value) return;
  actionBusy.value = true; error.value = '';
  let saved = 0;
  try {
    const current = await loadEventWorkspace();
    const ids = [...selected.value];
    const root = current.events.find(e => e.id === seriesRoot.value);
    if (!root || !ids.includes(root.id) || ids.length < 2) throw new Error('请选择至少两场活动及系列入口。');
    const parent = e => e.parent_event_id || e.attributes?.parent_event_id || '';
    if (current.events.some(e => ids.includes(parent(e)) && !ids.includes(e.id))) throw new Error('所选活动还关联着未勾选的场次，请将这些场次一起勾选后重试，避免拆散原系列。');
    const rows = ids.map(id => current.events.find(e => e.id === id));
    if (rows.some(e => !e)) throw new Error('活动已发生变化，请刷新后重新选择。');
    for (const event of [root, ...rows.filter(e => e.id !== root.id)]) {
      const parentId = event.id === root.id ? '' : root.id;
      await saveEventWithTasks({...event, parent_event_id: parentId || null, attributes: {...event.attributes, parent_event_id: parentId}}, current.tasks.filter(t => t.event_id === event.id));
      saved++;
    }
    seriesOpen.value = false; selected.value = [];
    await load(); notice.value = `已将 ${saved} 场活动归为同一系列，各场日期及资料保持独立。`;
  } catch(e) {
    error.value = `归组未完成（已保存 ${saved} 场）：${e.message}`;
    if (saved) { seriesOpen.value = false; const message = error.value; await load(); error.value = message; }
  } finally { actionBusy.value = false; }
}
async function runAction(ids, operation) {
  if(operation==='delete'&&ids.some(id=>!canDelete([...workspace.value.events,...deletedEvents.value].find(e=>e.id===id),actor.value))){error.value='公共内容不能删除，请只选择自己创建的内容。';return;}

  if (!ids.length || actionBusy.value) return;
  if(operation==='publish'){const problems=publicationIssues(ids,workspace.value.events,workspace.value.tasks);if(problems.length){publishProblems.value=problems;publishProblemsOpen.value=true;return;}}
  const label = operation === 'delete' ? '移入回收站（3天后自动清除）' : operation === 'restore' ? '恢复为草稿' : '即刻发布';
  if (!window.confirm(`确定${label} ${ids.length} 个活动？`+(operation==='delete'?'\n'+ids.map(id=>workspace.value.events.find(e=>e.id===id)?.title||id).join('\n'):''))) return;
  actionBusy.value = true;
  error.value = '';
  try {
    if (operation === 'restore') await rpc('chob_restore_events', { event_ids: ids });
    else await manageEvents(ids, operation);
    selected.value = selected.value.filter(id=>!ids.includes(id));if(operation==='publish'){publishProblemsOpen.value=false;publishProblems.value=[];}
    notice.value = `已${label} ${ids.length} 个活动。`;
    if(operation==='delete'){const changed=new Set(ids),stamp=new Date().toISOString();workspace.value=patchActionWorkspace(workspace.value,ids,{events:workspace.value.events.filter(e=>changed.has(e.id)).map(e=>({...e,attributes:{...e.attributes,admin_deleted_at:stamp}})),tasks:workspace.value.tasks.filter(t=>changed.has(t.event_id))});}
    try{const fresh=await readActionRows(supabase,ids);workspace.value=scopeEventWorkspace(patchActionWorkspace(workspace.value,ids,fresh),null);page.value=Math.min(page.value,totalPages.value);}catch(refreshError){error.value='操作已确认成功，但列表更新失败：'+refreshError.message+'。请点击刷新核对，请勿重复操作。';}
   } catch (e) { error.value = e.message;if(operation==='publish'){publishProblems.value=ids.map(id=>{const event=workspace.value.events.find(e=>e.id===id);return {id,title:event?.title||'活动已变动',date:event?.date||'',message:'服务端未完成发布：'+e.message+'（尚未定位到具体字段，请核对或刷新）'};});publishProblemsOpen.value=true;} }
  finally { actionBusy.value = false; }
}
const pendingMerge = ref(null);
async function mergePair(pair, keepId, confirmed = false) {
  if (actionBusy.value || pair.events.length !== 2) return;
  const keep = pair.events.find(e => e.id === keepId);
  if (!keep || pair.events.some(e => e.date !== keep.date || (e.attributes?.end_date || e.date) !== (keep.attributes?.end_date || keep.date))) {
    error.value = '不同日期或场次请分别保留。'; return;
  }
  if (!confirmed) { pendingMerge.value = {pair, keepId}; return; }
  actionBusy.value = true; error.value = '';
  try {
    await rpc('chob_review_duplicates', {record_ids: pair.events.map(e => e.id), keep_id: keepId, decision: 'merge'});
    pendingMerge.value = null; selected.value = []; notice.value = '已合并同一活动，收藏、事项和来源关系已保留。'; await load();
  } catch (e) { error.value = e.message; }
  finally { actionBusy.value = false; }
}
const companies = computed(() =>
  [
    ...new Set(workspace.value.events.map((e) => e.company).filter(Boolean)),
  ].sort(),
);
const artistTypes = computed(() =>
  [
    ...new Set(
      workspace.value.events
        .flatMap(e => eventArtistTypeKeys(e, workspace.value.artists))
        .filter(Boolean),
    ),
  ].sort(),
);
const search = ref(''),
  status = ref(''),
  page = ref(1),
  taskType = ref(''),
  date = ref(bangkokDate());
const utility = computed(()=>({EventDiagnostics:'数据异常',EventTrash:'回收站',EventDuplicates:'相似活动',EventIgnored:'已忽略'})[route.name]||'');
const isTasks = computed(() => route.name === 'Tasks');
const taskList = ref('pending'), completionBusy = ref(''), currentTime = ref(Date.now());
let completionTimer;
const filtered = computed(() =>
  filterSortEvents(
    scopeRows(workspace.value.events,contentScope.value==='submitted'?'all':contentScope.value,accessAuth.user?.id,teamIds.value).filter(e=>contentScope.value!=='submitted'||e.user_submitted),
    workspace.value.artists,
    workspace.value.types,
    {
      pairs: workspace.value.pairs || [],
      search: search.value,
      status: status.value,
      company: company.value,
      type: eventType.value,
      artistType: artistType.value,
      sort: sort.value,
    },
  ),
);
const similarPage = ref(1), similarOpen = ref(false);
function onSimilarToggle(event) {
  if (event.target.isConnected) similarOpen.value = event.target.open;
}
const ignoredRecords = ref([]), ignoreBusy = ref(false), ignoredOpen = ref(false), ignoredPage = ref(1);
const ignoredKeys = computed(() => new Set(ignoredRecords.value.map(r => r.event_a + ':' + r.event_b)));
const ignoredPairs = computed(() => ignoredRecords.value.map(r => ({...r, key: r.event_a + ':' + r.event_b, events: [r.event_a,r.event_b].map(id => workspace.value.events.find(e => e.id === id)).filter(Boolean)})).filter(p => p.events.length === 2));
async function setIgnored(pair, ignore) {
  if (ignoreBusy.value) return;
  ignoreBusy.value = true; error.value = '';
  const [a,b] = pair.key.split(':');
  try {
    const result = ignore
      ? await supabase.from('chob_similarity_ignores').insert({event_a:a,event_b:b})
      : await supabase.from('chob_similarity_ignores').delete().eq('event_a',a).eq('event_b',b);
    if (result.error && !(ignore && result.error.code === '23505')) throw result.error;
    ignoredRecords.value = await allRows('chob_similarity_ignores');
    notice.value = ignore ? '已忽略这对活动，可在“已忽略”中恢复。' : '已恢复相似活动检查。';
  } catch(e) { error.value = '操作失败：' + e.message; }
  finally { ignoreBusy.value = false; }
}
const compareSimilar=createSimilarityFinder();
const allSimilarPairs = computed(() => compareSimilar(workspace.value.events));
const similarPairs = computed(() => {
  const ids = new Set(filtered.value.map(e => e.id));
  return allSimilarPairs.value.filter(p => !ignoredKeys.value.has(p.key) && p.events.some(e => ids.has(e.id)));
});
const visibleSimilar = computed(() => similarPairs.value.slice(0, similarPage.value * 10));

const visible = computed(() =>
  filtered.value.slice((page.value - 1) * 20, page.value * 20),
);
const totalPages = computed(() =>
  Math.max(1, Math.ceil(filtered.value.length / 20)),
);
const tasksForDate = computed(() =>
  workspace.value.tasks
    .filter(
      (t) =>
        (taskList.value === 'closed'
          ? taskCompletion(t, parentEvent(t), currentTime.value).closed && !!t.start_date && t.start_date <= date.value
          : taskActiveOn(t, date.value, parentEvent(t), currentTime.value)) &&
        t.status === 'published' &&
        (!taskType.value || taskCategory(t.task_type) === taskType.value),
    )
    .filter((t) => {
      const e = workspace.value.events.find((e) => e.id === t.event_id);
      return (
        e &&
        e.status === 'published' &&
        !e.cancelled_at &&
        (!e.scheduled_publish_at ||
          new Date(e.scheduled_publish_at) <= new Date())
      );
    })
    .sort(taskList.value === 'closed'
      ? (a,b) => String(b.updated_at || '').localeCompare(String(a.updated_at || '')) || compareTasks(a,b)
      : compareTasks),
);
const editingTasks = computed(() =>
  editing.value
    ? workspace.value.tasks.filter((t) => t.event_id === editing.value.id)
    : [],
);
watch([search, status, company, eventType, artistType, sort], () => {
  page.value = 1;
  selected.value = [];
});
function addSession(event){copying.value=true;editing.value=copyEvent(event);editing.value.attributes.parent_event_id=event.parent_event_id||event.attributes?.parent_event_id||event.id;modal.value=true;}
function duplicate(event){copying.value=true;editing.value=copyEvent(event);modal.value=true;}
function edit(event = null) {
 if(event&&['official_account','company_staff'].includes(actor.value.role)&&event.created_by!==actor.value.id&&!(actor.value.role==='official_account'&&teamIds.value.includes(event.created_by))){error.value='此公共内容仅可查看；请从我的内容或所属成员内容中编辑。';return;}

  copying.value=false;
  editing.value = event;
  modal.value = true;
}
async function load() {
  loading.value = true;
  error.value = '';
  ready.value = false;
  try {
    const [nextWorkspace, nextIgnored] = await Promise.all([loadEventWorkspace(), allRows('chob_similarity_ignores')]);
    workspace.value = scopeEventWorkspace(nextWorkspace, null);
    ignoredRecords.value = nextIgnored;
    ready.value = true;
    page.value = Math.min(page.value, totalPages.value);
  } catch (e) {
    error.value = `读取失败：${e.message}。请确认已执行 004_event_form_import.sql。`;
  } finally {
    loading.value = false;
  }
}
async function saved(result) {
  modal.value = false;
  notice.value = '活动与参与事项已一起保存。';
  const id=result?.id||result?.event?.id||(!copying.value&&editing.value?.id);
  if(!id){error.value='保存已成功，但返回结果缺少活动编号，请点击刷新核对，请勿重复保存。';return;}
  try{const fresh=await readActionRows(supabase,[id]);workspace.value=scopeEventWorkspace(patchActionWorkspace(workspace.value,[id],fresh),null);page.value=Math.min(page.value,totalPages.value);}catch(e){error.value='保存已成功，但局部更新失败：'+e.message+'。请点击刷新核对，请勿重复保存。';}
}
function parentEvent(task) {
  return workspace.value.events.find((e) => e.id === task.event_id);
}
function openFromTask(task) {
  edit(parentEvent(task));
}
function completionState(task) { return taskCompletion(task, parentEvent(task), currentTime.value); }
async function setCompletion(task, value) {
  if (completionBusy.value) return;
  completionBusy.value = task.id;
  error.value = ''; notice.value = '';
  try {
    const parent = parentEvent(task);
    const result = await rpc('chob_set_task_completion', completionRequest(task, parent, value));
    if (result?.task?.id !== task.id || !result.event_updated_at) throw Error('保存结果不完整，请刷新确认。');
    workspace.value.tasks = workspace.value.tasks.map(item => item.id === task.id ? result.task : item);
    workspace.value.events = workspace.value.events.map(item => item.id === parent.id ? { ...item, updated_at: result.event_updated_at } : item);
    currentTime.value = Date.now();
    const next = taskCompletion(result.task, parentEvent(result.task), currentTime.value);
    notice.value = value === 'open'
      ? next.closed ? '手动标记已清除；活动已结束或事项已截止，仍保留在已结束列表。' : '事项已恢复到待办列表。'
      : `已标记为${completionLabel(value)}，已从待办列表移出。`;
  } catch (e) { error.value = e.message; }
  finally { completionBusy.value = ''; }
}
async function openLinkedEvent(){
 const id=typeof route.query.edit==='string'?route.query.edit:'';
 if(!id||!ready.value)return;
 const target=workspace.value.events.find(e=>e.id===id);
 if(target)edit(target);else error.value='该活动已不存在或已移入回收站，请返回统计页面重新查询。';
 const query={...route.query};delete query.edit;await router.replace({query});
}
watch(()=>route.query.edit,()=>{if(!loading.value)openLinkedEvent();});
onMounted(async () => { await load();await openLinkedEvent(); completionTimer = setInterval(() => { currentTime.value = Date.now(); }, 60000); });
onUnmounted(() => clearInterval(completionTimer));
</script>
<template><div class="flex gap-3 mb-6" aria-label="活动归属"><button :class="contentScope==='public'?'btn-primary':'btn-secondary'" :aria-pressed="contentScope==='public'" @click="contentScope='public';page=1">公共活动</button><button :class="contentScope==='mine'?'btn-primary':'btn-secondary'" :aria-pressed="contentScope==='mine'" @click="contentScope='mine';page=1">我的活动</button><button v-if="actor.role==='admin'" :class="contentScope==='submitted'?'btn-primary':'btn-secondary'" :aria-pressed="contentScope==='submitted'" @click="contentScope='submitted';page=1">投稿活动</button><button v-if="['admin','official_account'].includes(actor.role)" :class="['all','team'].includes(contentScope)?'btn-primary':'btn-secondary'" :aria-pressed="['all','team'].includes(contentScope)" @click="contentScope=actor.role==='admin'?'all':'team';page=1">{{actor.role==='admin'?'全部活动':'我的团队内容'}}</button></div><p v-if="contentScope==='public'" class="mb-6 text-sm">公共活动仅显示已发布内容。查看草稿请切换到 <button class="btn-secondary" @click="contentScope=actor.role==='admin'?'all':'mine';page=1">{{actor.role==='admin'?'全部活动':'我的活动'}}</button>。</p>
  <div class="space-y-6 events-workspace" :class="{'utility-page':utility}">
    <header class="flex flex-wrap gap-4 items-center justify-between">
      <div>
        <h1 class="text-2xl font-bold">
          {{ utility || (route.name === 'SubmissionEvents' ? '投稿活动管理' : isTasks ? '事项管理' : '活动管理') }}
        </h1>
        <p class="text-gray-500 mt-2">
          {{
            isTasks
              ? '直接标记事项状态，前台待办列表会同步更新。'
              : '管理活动与提前参与步骤，一处录入，关联展示。'
          }}
        </p>
      </div>
      <div v-if="!utility && route.name !== 'SubmissionEvents'" class="flex flex-wrap gap-3">
        <button class="btn-secondary" :disabled="!ready || loading" @click="monthlyOpen = true">月行程图导入</button>
        <button v-if="facebookImageEvents.length" class="btn-secondary" :disabled="repairBusy || loading" @click="repairImages">{{repairBusy?'正在转存 FB 图片…':'转存现有 FB 图片（'+facebookImageEvents.length+' 场）'}}</button>
        <button
          class="btn-secondary"
          :disabled="!ready || loading"
          @click="router.push('/import')"
        >
          批量导入</button
        ><button
          class="btn-primary"
          :disabled="!ready || loading"
          @click="edit()"
        >
          ＋ 新建活动
        </button>
      </div>
    </header>
    <p
      v-if="notice"
      role="status"
      class="bg-green-50 text-green-800 p-3 rounded-lg"
    >
      {{ notice }}
    </p>
    <div
      v-if="error"
      role="alert"
      class="bg-red-50 text-red-700 p-4 rounded-lg"
    >
      {{ error }} <button class="underline ml-2" @click="load">重试</button>
    </div>
    <p v-if="loading" role="status" class="p-8 text-gray-500">
      正在加载活动与事项…
    </p>
    <template v-else-if="ready">
      <section v-if="route.name==='EventDiagnostics'" class="utility-content space-y-3">
        <p class="text-gray-500">共 {{dataProblems.length}} 项待检查</p>
        <template v-if="true">
          <p class="text-sm text-gray-500">检查当前管理列表中的活动及已发布事项。修改保存后自动复查；不包含网络、权限或服务故障。</p>
          <p v-if="!dataProblems.length" class="text-green-700">未发现字段异常。</p>
          <article v-for="(issue,index) in dataProblems" :key="issue.event.id+issue.field+index" class="border rounded-lg p-3 flex flex-wrap justify-between gap-3">
            <div><p class="font-semibold">{{issue.event.title||'未命名活动'}} · {{issue.event.date}}</p><p class="text-sm text-red-700">{{issue.field}}：{{issue.value}}</p><p class="text-sm">{{issue.reason}}</p></div>
            <button class="btn-secondary" @click="edit(issue.event)">修改活动</button>
          </article>
        </template>
      </section>

      <section v-if="route.name==='EventTrash'" class="utility-content space-y-3">
        <p class="text-gray-500">可恢复 {{recoverableCount}} 场 · 已过期留档 {{deletedEvents.length-recoverableCount}} 场 · 当前匹配 {{trashVisible.length}} 场</p><div class="flex flex-wrap gap-3"><input v-model="trashQuery" class="input-field" aria-label="搜索回收站" placeholder="搜索活动、艺人、日期、地点或编号"/><select v-model="trashMode" class="input-field" aria-label="回收站范围"><option value="recoverable">三天内可恢复</option><option value="expired">已过期留档</option><option value="all">全部记录</option></select><select v-model="trashSort" class="input-field" aria-label="回收站排序"><option value="deleted-desc">删除时间：最新优先</option><option value="deleted-asc">删除时间：最早优先</option><option value="expiry-asc">恢复截止：最早优先</option><option value="today-first">今天起的活动优先</option><option value="date-asc">活动日期：从近到远</option><option value="date-desc">活动日期：从远到近</option><option value="created_at-desc">录入时间：最新优先</option><option value="artist-asc">艺人名称：升序</option><option value="title-asc">活动名称：升序</option><option value="company-asc">公司：升序</option><option value="type-asc">活动类型：升序</option></select><select v-model="trashCompany" class="input-field"><option value="">全部公司</option><option v-for="c in [...new Set(deletedEvents.map(e=>e.company).filter(Boolean))]" :key="c">{{c}}</option></select><select v-model="trashType" class="input-field"><option value="">全部活动类型</option><option v-for="t in ACTIVITY_TYPES" :key="t.id" :value="t.id">{{recordLabel(t)}}</option></select><button class="btn-secondary" @click="load">刷新</button></div>
        <template v-if="true">
          <p class="text-sm text-gray-500">删除后有3天恢复期。到期每5分钟检查清理；关联事项、来源或审核历史的记录会留档，不再提供恢复。默认只显示可恢复活动。恢复后活动及事项均为草稿，需确认后重新发布。</p>
          <p v-if="!trashVisible.length" class="text-gray-500">当前条件下没有记录，可调整搜索或切换范围。</p>
          <article v-for="event in trashVisible.slice(0,trashLimit)" :key="event.id" class="border rounded-lg p-3 flex flex-wrap justify-between gap-3">
            <div><p class="font-semibold">{{ event.title || '未命名活动' }}</p><p class="text-sm">活动日期：{{ event.date }} · 删除时间：{{ trashDate(event.attributes.admin_deleted_at) }}</p><p class="text-sm text-gray-500">恢复截止：{{ trashDate(event.trash_expires_at) }}</p></div>
            <button class="btn-secondary" :disabled="actionBusy || !recoverable(event,currentTime)" @click="runAction([event.id], 'restore')">恢复为草稿</button>
          </article>
<button v-if="trashVisible.length>trashLimit" class="btn-secondary" @click="trashLimit+=40">显示更多</button>
        </template>
      </section>
      <template v-if="!isTasks">
        <div v-if="!utility || route.name==='EventDuplicates'" class="flex flex-wrap gap-3">
          <input
            v-model="search"
            aria-label="搜索活动"
            placeholder="搜索艺人、活动、场地、公司"
            class="input-field sm:!w-80"
          /><select
            v-model="status"
            aria-label="活动状态"
            class="input-field sm:!w-44"
          >
            <option value="">全部状态</option>
            <option value="past">过往活动</option>
            <option
              v-for="(label, value) in EVENT_STATUSES"
              :key="value"
              :value="value"
            >
              {{ label }}
            </option></select
          ><select
            v-model="company"
            aria-label="公司筛选"
            class="input-field sm:!w-44"
          >
            <option value="">全部公司</option>
            <option v-for="c in companies" :key="c">{{ c }}</option>
          </select>
          <select
            v-model="eventType"
            aria-label="活动类型筛选"
            class="input-field sm:!w-44"
          >
            <option value="">全部活动类型</option>
            <option v-for="t in ACTIVITY_TYPES" :key="t.id" :value="t.id">
              {{ recordLabel(t) }}
            </option>
          </select>
          <select
            v-model="artistType"
            aria-label="艺人类别筛选"
            class="input-field sm:!w-44"
          >
            <option value="">全部艺人类别</option>
            <option v-for="t in artistTypes" :key="t" :value="t">{{ artistTypeLabels[t] || t }}</option>
          </select>
          <select v-model="sort" aria-label="排序" class="input-field sm:!w-48">
            <option value="today-first">今天起的活动优先</option>
            <option value="date-asc">活动日期：从近到远</option>
            <option value="date-desc">活动日期：从远到近</option>
            <option value="created_at-desc">录入时间：最新优先</option>
            <option value="artist-asc">艺人名称：升序</option>
            <option value="title-asc">活动名称：升序</option>
            <option value="company-asc">公司：升序</option>
            <option value="type-asc">活动类型：升序</option></select
          ><button class="btn-secondary" @click="load">刷新</button>
        </div>
        <details v-if="route.name==='EventDuplicates'" open @toggle="onSimilarToggle" class="bg-white rounded-xl border p-4">
          <summary class="cursor-pointer font-semibold">相似活动（≥80%） · {{ similarPairs.length }} 对</summary>
          <p class="text-sm text-gray-500 my-3">按名称、重叠日期和艺人综合比较，仅供查重参考。保留当前筛选命中的活动及其相似记录；不同日期的独立场次不列入。</p>
          <article v-for="pair in visibleSimilar" :key="pair.key" class="border-t py-4">
            <button class="btn-secondary mb-2" :disabled="ignoreBusy" @click="setIgnored(pair, true)">忽略：不是重复活动</button>
            <p class="font-semibold">相似度 {{ pair.percent }}% <small class="font-normal text-gray-500">名称 {{ pair.titlePercent }}% · 艺人 {{ pair.artistPercent }}% · 日期重叠</small></p>
<div class="grid md:grid-cols-2 gap-5 mt-3"><EventCompareCard v-for="event in pair.events" :key="event.id" :event="event" :artists="workspace.artists" :busy="actionBusy" @edit="edit(event)" @delete="runAction([event.id],'delete')" @keep="runAction(pair.events.filter(e=>e.id!==event.id).map(e=>e.id),'delete')" @merge="mergePair(pair,event.id)" @duplicate="duplicate(event)" @session="addSession(event)"/></div>
            <div v-if="pendingMerge?.pair.key === pair.key" class="border rounded-lg p-3 mt-3">
              <p>确认这两条为同一活动，并已核对保留记录的完整阵容和信息。</p>
              <p>保留：{{ pair.events.find(e => e.id === pendingMerge.keepId)?.title }}</p>
              <p>另一条将撤回，收藏、事项和来源将关联到保留活动。</p>
              <button class="btn-secondary" :disabled="actionBusy" @click="mergePair(pair, pendingMerge.keepId, true)">确认合并</button>
              <button class="btn-ghost" :disabled="actionBusy" @click="pendingMerge = null">取消合并</button>
            </div>
          </article>
          <p v-if="!similarPairs.length" class="text-gray-500">暂无达到 80% 的相似活动。</p>
          <button v-if="visibleSimilar.length < similarPairs.length" class="btn-secondary mt-3" @click="similarPage++">显示更多</button>
        </details>
        <details v-if="route.name==='EventIgnored'" open @toggle="e => { if (e.target.isConnected) ignoredOpen = e.target.open; }" class="bg-white rounded-xl border p-4">
          <summary class="cursor-pointer font-semibold">已忽略 · {{ ignoredPairs.length }} 对</summary>
          <p class="text-sm text-gray-500 my-3">已确认不重复的活动组合，后台成员共享；忽略不会删除活动。</p>
          <article v-for="pair in ignoredPairs.slice(0, ignoredPage * 10)" :key="pair.key" class="border-t py-3">
            <div v-for="event in pair.events" :key="event.id" class="my-2">
              <strong>{{ event.title }}</strong> · {{ event.date }}<span v-if="event.attributes?.end_date"> — {{ event.attributes.end_date }}</span>
              <p class="text-sm text-gray-500">{{ eventArtistNames(event, workspace.artists) }} · {{ event.location || '场地待定' }}</p>
              <button class="btn-ghost" @click="edit(event)">编辑</button>
            </div>
            <button class="btn-secondary" :disabled="ignoreBusy" @click="setIgnored(pair, false)">恢复检查</button>
          </article>
          <p v-if="!ignoredPairs.length" class="text-gray-500 mt-3">暂无已忽略活动。</p>
          <button v-if="ignoredPairs.length > ignoredPage * 10" class="btn-secondary" @click="ignoredPage++">显示更多</button>
        </details>
        <template v-if="!utility">
        <div class="flex flex-wrap items-center gap-3">
          <label><input type="checkbox" :checked="!!selectable.length && selectable.every(id=>selected.includes(id))" @change="toggleAll" /> 选中当前页全部</label>
          <button v-if="route.name !== 'SubmissionEvents'" class="btn-secondary" :disabled="actionBusy || selected.length < 2" @click="openSeries">归为同一系列</button>
          <button class="btn-secondary" :disabled="actionBusy || !selected.length" @click="runAction(selected, 'publish')">批量即刻发布</button>
          <button class="btn-secondary text-red-700" :disabled="actionBusy || !selected.length || selected.some(id=>!canDelete(workspace.events.find(e=>e.id===id),actor))" @click="runAction(selected, 'delete')">批量删除</button>
        </div>
        <div class="bg-white rounded-xl border overflow-x-auto">
          <table class="w-full text-left text-sm">
            <thead class="bg-gray-50 text-gray-500">
              <tr>
                <th class="p-4">选择</th>
                <th class="p-4">艺人 / 活动</th>
                <th class="p-4">活动日期</th>
                <th class="p-4">状态</th>
                <th class="p-4">参与事项</th>
                <th class="p-4">操作</th>
              </tr>
            </thead>
            <tbody class="divide-y">
              <tr v-for="event in visible" :key="event.id">
                <td class="p-4"><input v-model="selected" type="checkbox" :value="event.id" :aria-label="`选择${event.title}`" /></td>
                <td class="p-4">
                  <p class="font-semibold">
                    {{
                      eventArtistNames(event, workspace.artists) || '未关联艺人'
                    }}
                  </p>
                  <p class="mt-1">{{ event.title }}</p>
                  <p class="text-gray-500 mt-1">
                    {{ event.location || '场地待定' }}
                  </p>
                </td>
                <td class="p-4 whitespace-nowrap">
                  {{ event.date || '日期待定' }}<br /><span
                    class="text-gray-500"
                    >{{
                      event.attributes?.time_text || event.time?.slice(0, 5)
                    }}</span
                  >
                </td>
                <td class="p-4">
                  <span
                    class="badge"
                    :class="
                      event.status === 'published'
                        ? 'badge-success'
                        : 'badge-warning'
                    "
                    >{{
                      event.cancelled_at ||
                      event.attributes?.event_status === 'cancelled'
                        ? '已取消'
                        : event.attributes?.event_status === 'postponed'
                          ? '已延期'
                          : EVENT_STATUSES[event.status] || event.status
                    }}</span
                  ><small
                    v-if="event.attributes?.recurring_daily"
                    class="block mt-1"
                    >连续多日</small
                  >
                </td>
                <td class="p-4">
                  {{
                    workspace.tasks.filter((t) => t.event_id === event.id)
                      .length
                  }}
                  条
                </td>
                <td class="p-4">
                  <button
                    class="btn-ghost whitespace-nowrap"
                    @click="edit(event)"
                  >
                    编辑
                  </button>
                  <button v-if="route.name !== 'SubmissionEvents'" class="btn-ghost whitespace-nowrap" @click="duplicate(event)">复制活动</button><button v-if="route.name !== 'SubmissionEvents'" class="btn-ghost whitespace-nowrap" @click="addSession(event)">新增场次</button>
                  <button class="btn-ghost text-red-700" :disabled="actionBusy||!canDelete(event,actor)" @click="runAction([event.id], 'delete')">删除</button>
                </td>
              </tr>
              <tr v-if="!visible.length">
                <td colspan="6" class="p-12 text-center text-gray-500">
                  {{
                    workspace.events.length
                      ? '没有符合条件的活动。'
                      : '还没有活动。点击“新建活动”开始录入。'
                  }}
                </td>
              </tr>
            </tbody>
          </table>
        </div>
        <div class="flex justify-between items-center text-sm">
          <span>共 {{ filtered.length }} 个活动</span>
          <div class="flex gap-3 items-center">
            <button class="btn-secondary" :disabled="page <= 1" @click="page--">
              上一页</button
            ><span>{{ page }} / {{ totalPages }}</span
            ><button
              class="btn-secondary"
              :disabled="page >= totalPages"
              @click="page++"
            >
              下一页
            </button>
          </div>
        </div>
        </template>
      </template>
      <template v-else>
        <div class="flex flex-wrap gap-3">
          <label>事项列表<select v-model="taskList" class="input-field mt-1"><option value="pending">待办</option><option value="closed">已结束</option></select></label>
          <label
            >查看日期<input
              v-model="date"
              type="date"
              class="input-field mt-1" /></label
          ><label
            >事项分类<select v-model="taskType" class="input-field mt-1">
              <option value="">全部分类</option>
              <option v-for="t in TASK_TYPES" :key="t.value" :value="t.value">
                {{ t.label }}
              </option>
            </select></label
          >
        </div>
        <p class="text-sm text-gray-500">
          {{ taskList === 'pending' ? '只显示所选日期覆盖且尚未结束的事项。活动结束、事项截止或标记已售罄／已出名单后自动移出。' : '保留已开始的已结束事项供查看，可清除手动标记；活动已结束或事项已截止时不会重新进入待办。' }}
        </p>
        <div class="grid lg:grid-cols-2 gap-4">
          <article
            v-for="task in tasksForDate"
            :key="task.id"
            class="card-hover text-left space-y-3"
          >
            <span class="badge badge-primary">{{
              taskLabel(task.task_type)
            }}</span>
            <h2 class="font-bold text-lg">{{ task.title }}</h2>
            <p class="font-semibold">
              {{ eventArtistNames(parentEvent(task), workspace.artists) }}
            </p>
            <p>{{ parentEvent(task)?.title }}</p>
            <p class="text-sm text-gray-600">
              办理期间：{{ task.start_date }}
              {{ task.start_time?.slice(0, 5) }} — {{ task.end_date }}
              {{ task.end_time?.slice(0, 5) }}
            </p>
            <p class="text-sm font-semibold">
              活动举行：{{ parentEvent(task)?.date || '待定' }}
            </p>
            <p v-if="completionState(task).closed" class="text-sm font-semibold">{{ completionLabel(completionState(task)) }}</p>
            <TaskCompletionControl :model-value="completionValue(task)" :automatic-label="!task.is_closed && completionState(task).closed ? completionLabel(completionState(task)) : ''" :label="`${task.title}状态`" :disabled="!!completionBusy" @update:model-value="value => setCompletion(task, value)" />
            <button type="button" class="text-primary-600 text-sm" :disabled="!!completionBusy" @click="openFromTask(task)">编辑所属活动与参与规则 →</button>
          </article>
        </div>
        <div v-if="!tasksForDate.length" class="card text-gray-500">
          {{ taskList === 'pending' ? '该日期没有待办事项。' : '没有已结束的事项。' }}草稿、已撤回事项，以及未公开活动下的事项不会显示。<button
            class="text-primary-600 underline ml-2"
            @click="router.push('/events')"
          >
            前往活动管理
          </button>
        </div>
      </template>
    </template>
    <MonthlyImportModal v-if="monthlyOpen" :workspace="workspace" @close="monthlyOpen=false" @imported="load" />

    <EventFormModal
      v-if="modal"
      :event="editing"
      :copying="copying"
      :events="workspace.events"
      :tasks="editingTasks"
      :artists="workspace.artists"
      :types="workspace.types"
      :conditions="workspace.conditions"
      :pairs="workspace.pairs"
      @close="modal = false"
      @saved="saved"
    />
  </div>
  <div v-if="seriesOpen" class="series-overlay" @click.self="!actionBusy && (seriesOpen = false)">
    <section role="dialog" aria-modal="true" aria-labelledby="series-title" class="series-dialog">
      <h2 id="series-title">归为同一系列</h2>
      <p>已选择 {{ seriesSelection.length }} 场。选择一场作为系列入口，各场保留独立的日期、嘉宾和海报。</p>
      <label>系列入口<select v-model="seriesRoot" :disabled="actionBusy"><option v-for="event in seriesSelection" :key="event.id" :value="event.id">{{ event.date }} · {{ event.title }}</option></select></label>
      <ul><li v-for="event in seriesSelection" :key="event.id">{{ event.date }} {{ event.time }} · {{ event.title }}<strong v-if="event.id === seriesRoot"> · 入口</strong></li></ul>
      <p v-if="error" role="alert" class="text-red-700">{{ error }}</p>
      <footer><button class="btn-secondary" :disabled="actionBusy" @click="seriesOpen = false">取消</button><button class="btn-primary" :disabled="actionBusy" @click="saveSeries">{{ actionBusy ? '保存中…' : '确认归组' }}</button></footer>
    </section>
  </div>
<div v-if="publishProblemsOpen" class="publish-problem-backdrop"><section role="dialog" aria-modal="true" aria-label="批量发布问题" class="publish-problem-dialog"><h2>这些活动暂时无法发布</h2><p>发布未确认完成。若提示网络或服务端异常，请先核对活动状态；数据校验问题可修正后重试，或取消勾选。其他已选活动会保留。</p><article v-for="problem in publishProblems" :key="problem.id"><label><input v-model="selected" type="checkbox" :value="problem.id" /> {{problem.date}} · {{problem.title}}</label><p role="alert">{{problem.message}}</p><small>编号：{{problem.id}}</small><div><button type="button" @click="fixPublishProblem(problem.id)" :disabled="actionBusy">修正此条</button><button type="button" @click="deletePublishProblem(problem.id)" :disabled="actionBusy">删除此条</button></div></article><footer><button @click="unselectProblems" :disabled="actionBusy">取消勾选全部问题活动</button><button @click="publishProblemsOpen=false" :disabled="actionBusy">返回列表</button><button @click="runAction([...selected], 'publish')" :disabled="actionBusy||!selected.length">发布已选 {{selected.length}} 条</button></footer></section></div></template>

<style scoped>
.series-overlay{position:fixed;inset:0;z-index:100;background:#0005;backdrop-filter:blur(3px);display:flex;align-items:center;justify-content:center;padding:20px}.series-dialog{width:560px;max-width:100%;max-height:85dvh;overflow:auto;background:#f7f6f2;border:1px solid #dedbd4;border-radius:22px;padding:24px;box-shadow:0 24px 80px #0003}.series-dialog h2{font-size:22px;font-weight:700}.series-dialog p{font-size:14px;line-height:1.7;margin:12px 0;color:#6e706a}.series-dialog label{display:block;font-weight:600;font-size:14px}.series-dialog select{display:block;width:100%;margin-top:8px;background:white;border:1px solid #dedbd4;border-radius:12px;padding:12px;min-width:0}.series-dialog ul{max-height:240px;overflow:auto;margin:16px 0;font-size:13px}.series-dialog li{padding:10px 0;border-bottom:1px solid #e2dfd9;overflow-wrap:anywhere}.series-dialog footer{display:flex;justify-content:flex-end;gap:10px}
</style>

<style scoped>.publish-problem-backdrop{position:fixed;inset:0;background:#0006;z-index:1000;display:grid;place-items:center;padding:20px}.publish-problem-dialog{background:white;color:#202020;border-radius:14px;padding:24px;width:min(760px,100%);max-height:85vh;overflow:auto}.publish-problem-dialog h2{font-size:22px}.publish-problem-dialog article{border-top:1px solid #ddd;padding:16px 0}.publish-problem-dialog article p{color:#a13c32;margin:8px 0}.publish-problem-dialog button{border:1px solid #ccc;border-radius:8px;padding:8px 12px;margin:8px 8px 0 0}.publish-problem-dialog footer{position:sticky;bottom:-24px;background:white;padding:14px 0}.publish-problem-dialog small{display:block;color:#777}</style>
