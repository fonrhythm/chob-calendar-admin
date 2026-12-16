<script setup>
import { computed, ref, nextTick, watch } from "vue";
import { locateImportFailure, importRowSignature } from "@/lib/import-feedback";
import CompanyAttendancePicker from "./CompanyAttendancePicker.vue";
import ImportSurface from "./common/ImportSurface.vue";
import {
  csvImportRows,
  readImportRows,
  previewImport,
} from "@/lib/event-import";
import { recordLabel } from "@/lib/event-fields";
import { importEventBundles } from "@/lib/events";
const props = defineProps({ workspace: Object, fullPage: Boolean }),
  emit = defineEmits(["close", "saved", "imported"]);
const completed = ref(0),
  editingId = ref(""),
  importMode = ref("draft");
const editFields = {
  spectator_status: "围观情况（可围观/不可围观/留空）",
  name: "艺人（多人用 / 分隔）",
  activity: "活动名称",
  date: "日期",
  time: "时间",
  venue: "场地",
  city: "城市",
  category: "活动类型",
  region: "地区",
  participation_condition: "参与方式",
  picture_url: "图片链接",
  ticket_url: "活动链接（购票或原文）",
  note: "备注",
  sale_date: "开票日期",
  sale_time: "开票时间",
  sale_end_date: "开票结束日期",
  sale_end_time: "开票结束时间",
};
const rows = ref([]),
  filename = ref(""),
  error = ref(""),
  busy = ref(false),
  reading = ref(false),
  defaults = ref({ region: "", condition: "" });
const serverIssues = ref({}),
  errorRowId = ref("");
const signature = (row) =>
  importRowSignature(row.raw, defaults.value, importMode.value);
watch(
  () => {
    const row = rows.value.find((row) => row.id === errorRowId.value);
    return row ? signature(row) : "";
  },
  () => {
    const row = rows.value.find((row) => row.id === errorRowId.value),
      issue = serverIssues.value[errorRowId.value];
    if (
      errorRowId.value &&
      (!row || (issue && issue.signature !== signature(row)))
    ) {
      errorRowId.value = "";
      error.value = "";
    }
  },
);
const preview = computed(() =>
  previewImport(rows.value, props.workspace, defaults.value).map((row) => {
    const raw = rows.value.find((item) => item.id === row.event.id),
      issue = serverIssues.value[row.event.id];
    return {
      ...row,
      problems: [
        ...new Set([
          ...row.problems,
          ...(issue && raw && issue.signature === signature(raw)
            ? [issue.message]
            : []),
        ]),
      ],
    };
  }),
);
async function focusProblem(id = errorRowId.value) {
  statusFilter.value = "all";
  editingId.value = id;
  await nextTick();
  document
    .getElementById("import-row-" + id)
    ?.scrollIntoView({ block: "center", behavior: "smooth" });
}
function fieldHasProblem(key, problems) {
  const terms = {
    spectator_status: /围观/,
    name: /艺人|重复/,
    activity: /名称/,
    date: /日期|重复/,
    time: /时间/,
    venue: /场地|地址|重复/,
    city: /城市|地址|重复/,
    category: /类型|重复/,
    region: /地区/,
    participation_condition: /参与方式/,
    picture_url: /图片/,
    ticket_url: /链接/,
    sale_date: /开售|开票/,
    sale_time: /开售|开票/,
  };
  return problems.some((problem) => terms[key]?.test(problem));
}
const invalid = computed(
  () => preview.value.filter((r) => r.problems.length).length,
);
const eligible = computed(() =>
  preview.value.filter(
    (r) =>
      !r.problems.length &&
      (importMode.value === "draft" ||
        !r.event.attributes?.unmatched_import_names?.length),
  ),
);
const statusFilter = ref("all");
const filteredPreview = computed(() =>
  preview.value.filter(
    (r) =>
      statusFilter.value === "all" ||
      (statusFilter.value === "invalid"
        ? r.problems.length
        : !r.problems.length),
  ),
);
const activeRow = computed(() =>
  preview.value.find((r) => r.event.id === editingId.value),
);
const activeRaw = computed(() =>
  rows.value.find((r) => r.id === editingId.value),
);
defineExpose({
  hasUnsaved: () => rows.value.length > 0,
  isBusy: () => busy.value || reading.value,
});
let readId = 0;
async function choose(e) {
  const file = e.target.files?.[0];
  e.target.value = "";
  if (!file) return;
  if (
    rows.value.length &&
    !window.confirm("重新上传会替换当前未导入的内容，确定继续吗？")
  )
    return;
  const request = ++readId;
  reading.value = true;
  error.value = "";
  rows.value = [];
  serverIssues.value = {};
  errorRowId.value = "";
  filename.value = file.name;
  try {
    if (file.size > 5 * 1024 * 1024)
      throw new Error("文件超过 5 MB，请拆分后导入。");
    let result;
    if (/\.xlsx$/i.test(file.name)) {
      const { readSheet } = await import("read-excel-file/browser");
      result = readImportRows(await readSheet(file, 1));
    } else if (/\.csv$/i.test(file.name))
      result = csvImportRows(await file.text());
    else throw new Error("请选择 UTF-8 CSV 或 XLSX 文件。");
    if (request === readId) rows.value = result;
  } catch (e) {
    if (request === readId) error.value = e.message;
  } finally {
    if (request === readId) reading.value = false;
  }
}
async function submit() {
  const valid = eligible.value;
  if (busy.value || !valid.length) return;
  busy.value = true;
  error.value = "";
  errorRowId.value = "";
  try {
    await importEventBundles(
      valid.map((r) => ({ event: r.event, tasks: r.tasks })),
      importMode.value,
    );
    const ids = new Set(valid.map((r) => r.event.id));
    rows.value = rows.value.filter((r) => !ids.has(r.id));
    completed.value += valid.length;
    emit("imported");
    if (!rows.value.length) emit("saved");
  } catch (e) {
    const issue = locateImportFailure(e.message, valid);
    if (issue) {
      const row = rows.value.find((row) => row.id === issue.id);
      if (row)
        serverIssues.value = {
          ...serverIssues.value,
          [issue.id]: { message: issue.message, signature: signature(row) },
        };
      errorRowId.value = issue.id;
      error.value = issue.message;
      await focusProblem(issue.id);
      emit("imported");
    } else error.value = e.message;
  } finally {
    busy.value = false;
  }
}
async function toggleEditing(id) {
  editingId.value = editingId.value === id ? "" : id;
  if (
    props.fullPage &&
    editingId.value &&
    window.matchMedia("(max-width: 1000px)").matches
  ) {
    await nextTick();
    document
      .querySelector(".import-side-editor")
      ?.scrollIntoView({ block: "start", behavior: "smooth" });
  }
}
function downloadTemplate() {
  const a = document.createElement("a");
  a.href = import.meta.env.BASE_URL + "templates/events-import.xlsx";
  a.download = "活动导入模板.xlsx";
  a.click();
}
function removeRow(id) {
  rows.value = rows.value.filter((row) => row.id !== id);
  if (editingId.value === id) editingId.value = "";
}
</script>
<template>
  <ImportSurface
    :full-page="fullPage"
    title="批量导入活动"
    :busy="busy || reading"
    @close="emit('close')"
  >
    <div class="space-y-5" :class="{ 'import-studio': fullPage }">
      <p class="text-sm text-gray-600">
        支持 CSV / Excel（第一个工作表），每批最多 200
        条。先校验并预览，可在预览中修正，或先导入通过校验的行；剩余行保留供继续修改。
      </p>
      <div class="flex flex-wrap gap-3">
        <label class="btn-secondary cursor-pointer"
          >选择 CSV / XLSX<input
            type="file"
            accept=".csv,.xlsx"
            :disabled="busy || reading"
            class="sr-only"
            aria-label="选择导入文件"
            @change="choose" /></label
        ><button type="button" class="btn-ghost" @click="downloadTemplate">
          下载 Excel 模板
        </button>
      </div>
      <p class="text-sm text-gray-500">
        请删除模板中的提示行和示例活动后填写真实内容。未匹配艺人可先导入为待匹配草稿；日期、链接等错误需修正后再导入。
      </p>
      <div class="grid sm:grid-cols-2 gap-4">
        <label
          >缺失地区时使用<select
            v-model="defaults.region"
            :disabled="busy"
            aria-label="导入默认地区"
            class="input-field mt-1"
          >
            <option value="">请选择</option>
            <option>泰国</option>
            <option>其他国家或地区</option>
            <option>线上</option>
          </select></label
        ><label
          >缺失参与方式时使用<select
            v-model="defaults.condition"
            :disabled="busy"
            aria-label="导入默认参与方式"
            class="input-field mt-1"
          >
            <option value="">请选择</option>
            <option
              v-for="c in workspace.conditions"
              :key="c.code"
              :value="c.code"
            >
              {{ recordLabel(c) }}
            </option>
          </select></label
        >
      </div>
      <p v-if="completed" role="status">
        已导入 {{ completed }} 条，剩余 {{ rows.length }} 条待处理。
      </p>
      <p v-if="reading" role="status">正在读取文件…</p>
      <p
        v-if="error"
        role="alert"
        class="text-red-700 bg-red-50 p-3 rounded-lg"
      >
        {{ error }}
        <button
          v-if="errorRowId"
          type="button"
          class="underline ml-2"
          @click="focusProblem()"
        >
          定位问题行
        </button>
      </p>
      <template v-if="rows.length"
        ><p class="font-medium">
          {{ filename }} · {{ rows.length }} 条 · {{ invalid }} 条需修正
        </p>
        <div v-if="fullPage" class="import-filters">
          <button
            v-for="filter in [
              { id: 'all', label: '全部', count: preview.length },
              { id: 'invalid', label: '需修正', count: invalid },
              {
                id: 'valid',
                label: '通过校验',
                count: preview.length - invalid,
              },
            ]"
            :key="filter.id"
            :aria-pressed="statusFilter === filter.id"
            @click="statusFilter = filter.id"
          >
            {{ filter.label }} <span>{{ filter.count }}</span>
          </button>
        </div>
        <div
          class="import-workspace"
          :class="{ 'has-editor': fullPage && activeRow }"
        >
          <div
            class="import-table-scroll overflow-auto border rounded-lg"
            :class="{ 'max-h-72': !fullPage }"
          >
            <table class="w-full text-sm text-left">
              <thead class="bg-gray-50">
                <tr>
                  <th class="p-3">行</th>
                  <th class="p-3">艺人 / 活动</th>
                  <th class="p-3">日期</th>
                  <th class="p-3">检查结果</th>
                </tr>
              </thead>
              <tbody class="divide-y">
                <tr
                  v-for="r in filteredPreview"
                  :key="r.event.id"
                  :id="'import-row-' + r.event.id"
                  :class="{ 'bg-red-50': r.problems.length }"
                >
                  <td class="p-3">{{ r.line }}</td>
                  <td class="p-3">
                    <span
                      v-if="r.problems.length || r.warnings.length"
                      class="import-issue"
                      :class="
                        r.problems.length
                          ? 'import-issue-error'
                          : 'import-issue-warning'
                      "
                      role="img"
                      :aria-label="
                        (r.problems.length ? '需修正：' : '需注意：') +
                        [...r.problems, ...r.warnings].join('；')
                      "
                      :title="[...r.problems, ...r.warnings].join('；')"
                      >!</span
                    >
                    <b>{{ r.names || "未填写艺人" }}</b
                    ><button
                      class="btn-ghost"
                      @click="toggleEditing(r.event.id)"
                    >
                      编辑此行
                    </button>
                    <button
                      class="btn-ghost text-red-700"
                      :disabled="busy"
                      @click="removeRow(r.event.id)"
                    >
                      移除此行
                    </button>
                    <div
                      v-if="!fullPage && editingId === r.event.id"
                      class="import-editor"
                    >
                      <CompanyAttendancePicker v-model="rows.find(x=>x.id===r.event.id).raw.company_event" :artists="workspace.artists" /><label
                        v-for="(label, key) in editFields"
                        :key="key"
                        :class="{
                          'import-field-error': fieldHasProblem(
                            key,
                            r.problems,
                          ),
                        }"
                        >{{ label
                        }}<input
                          v-model="
                            rows.find((x) => x.id === r.event.id).raw[key]
                          "
                          :aria-label="label"
                          :disabled="busy"
                      /></label>
                    </div>
                    <p>{{ r.event.title }}</p>
                  </td>
                  <td class="p-3 whitespace-nowrap">
                    {{ r.event.date || "无效日期" }}
                  </td>
                  <td class="p-3">
                    <p v-for="p in r.problems" :key="p" class="text-red-700">
                      {{ p }}
                    </p>
                    <p v-for="w in r.warnings" :key="w" class="text-amber-800">
                      {{ w }}
                    </p>
                    <span
                      v-if="!r.problems.length && !r.warnings.length"
                      class="text-green-700"
                      >可导入</span
                    >
                  </td>
                </tr>
              </tbody>
            </table>
          </div>
          <aside
            v-if="fullPage && activeRow && activeRaw"
            class="import-side-editor"
          >
            <header>
              <div>
                <small>ROW {{ activeRow.line }}</small>
                <h2>编辑这一行</h2>
              </div>
              <button aria-label="收起行编辑" @click="editingId = ''">×</button>
            </header>
            <p
              v-for="problem in activeRow.problems"
              :key="problem"
              class="text-red-700 text-sm"
            >
              {{ problem }}
            </p>
            <CompanyAttendancePicker v-model="activeRaw.raw.company_event" :artists="workspace.artists" /><div class="import-editor">
              <label
                v-for="(label, key) in editFields"
                :key="key"
                :class="{
                  'import-field-error': fieldHasProblem(
                    key,
                    activeRow.problems,
                  ),
                }"
                >{{ label
                }}<input
                  v-model="activeRaw.raw[key]"
                  :disabled="busy"
                  :aria-label="label"
              /></label>
            </div>
            <p class="text-sm text-gray-500">
              修改即时参与校验，导入前不会写入数据库。
            </p>
          </aside>
        </div>
        <p v-if="invalid" class="text-sm text-gray-500">
          点击“编辑此行”即可直接修改。无法匹配的艺人会保留原始名称，导入后在后台完成匹配才能发布。
        </p></template
      >
      <div class="import-actionbar">
        <label v-if="rows.length" class="block"
          >导入方式
          <select
            v-model="importMode"
            class="input-field mt-1"
            :disabled="busy"
          >
            <option value="draft">保存为草稿</option>
            <option value="published">即刻发布</option>
          </select>
        </label>
        <p
          v-if="
            importMode === 'published' &&
            preview.some(
              (r) =>
                !r.problems.length &&
                r.event.attributes?.unmatched_import_names?.length,
            )
          "
          class="text-amber-800 text-sm"
        >
          待匹配艺人会留在预览中；可先发布其余活动，再切换为草稿导入这些行。
        </p>
        <div class="flex justify-end gap-3">
          <button
            class="btn-secondary"
            :disabled="busy || reading"
            @click="emit('close')"
          >
            取消</button
          ><button
            class="btn-primary"
            :disabled="busy || reading || !eligible.length"
            @click="submit"
          >
            {{
              busy
                ? "正在导入…"
                : `${importMode === "published" ? "即刻发布" : "导入草稿"} ${eligible.length} 条`
            }}
          </button>
        </div>
      </div>
    </div>
  </ImportSurface>
</template>

<style scoped>
.import-editor {
  display: grid;
  gap: 8px;
  min-width: 260px;
  max-height: 320px;
  overflow: auto;
}
.import-editor label {
  display: grid;
  gap: 3px;
}
.import-editor input {
  border: 1px solid #bbb;
  border-radius: 6px;
  padding: 6px;
}
.import-issue {
  display: inline-flex;
  align-items: center;
  justify-content: center;
  width: 20px;
  height: 20px;
  border-radius: 50%;
  font-weight: 800;
  margin-right: 8px;
  vertical-align: middle;
}
.import-issue-error {
  background: #b91c1c;
  color: white;
}
.import-issue-warning {
  background: #fef3c7;
  color: #92400e;
  border: 1px solid #d97706;
}
.import-field-error {
  color: #b91c1c;
}
.import-field-error input {
  border-color: #b91c1c;
  background: #fff1f2;
}

.import-studio .import-workspace {
  display: grid;
  grid-template-columns: minmax(0, 1fr);
  gap: 24px;
  align-items: start;
}
.import-studio .has-editor {
  grid-template-columns: minmax(0, 1fr) minmax(320px, 390px);
}
.import-table-scroll {
  min-width: 0;
}
.import-studio .import-table-scroll {
  max-height: 65dvh;
  border: 1px solid #e6e6e3;
  border-radius: 8px;
}
.import-studio thead {
  position: sticky;
  top: 0;
  z-index: 1;
  background: #f6f6f3;
}
.import-studio td {
  vertical-align: top;
}
.import-studio .import-side-editor {
  background: #f7f7f4;
  border: 1px solid #e6e6e3;
  border-radius: 8px;
  padding: 22px;
  position: sticky;
  top: 140px;
  min-width: 0;
}
.import-side-editor header {
  display: flex;
  justify-content: space-between;
  align-items: center;
  margin-bottom: 20px;
}
.import-side-editor header small {
  font-size: 10px;
  letter-spacing: 2px;
  color: #888;
}
.import-side-editor h2 {
  font-size: 22px;
  margin-top: 6px;
}
.import-studio .import-editor {
  max-height: none;
  overflow: visible;
  min-width: 0;
  gap: 16px;
}
.import-studio .import-editor input {
  width: 100%;
  padding: 10px;
  background: white;
  border: 1px solid #dcdcd7;
}
.import-filters {
  display: flex;
  gap: 6px;
  flex-wrap: wrap;
}
.import-filters button {
  padding: 8px 14px;
  border-radius: 40px;
  border: 1px solid #e5e5e0;
  font-size: 13px;
}
.import-filters [aria-pressed="true"] {
  background: #1b1c1a;
  color: white;
}
.import-filters span {
  margin-left: 8px;
  opacity: 0.6;
}
.import-studio .import-actionbar {
  position: fixed;
  bottom: 0;
  left: 0;
  right: 0;
  z-index: 20;
  background: #fffffff5;
  backdrop-filter: blur(16px);
  border-top: 1px solid #e6e6e3;
  padding: 18px 5vw;
  display: flex;
  flex-wrap: wrap;
  justify-content: space-between;
  align-items: center;
  gap: 16px;
}
.import-actionbar label {
  min-width: 180px;
}
.import-actionbar > p {
  flex-basis: 100%;
}
@media (max-width: 1000px) {
  .import-studio .has-editor {
    grid-template-columns: 1fr;
  }
  .import-studio .import-side-editor {
    position: static;
  }
  .import-studio .import-editor {
    grid-template-columns: repeat(2, minmax(0, 1fr));
  }
}
@media (max-width: 600px) {
  .import-studio .import-editor {
    grid-template-columns: 1fr;
  }
}
</style>
