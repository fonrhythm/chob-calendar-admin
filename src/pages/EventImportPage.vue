<script setup>
import { onMounted, onUnmounted, ref } from "vue";
import { onBeforeRouteLeave, useRouter } from "vue-router";
import { loadEventWorkspace } from "@/lib/events";
import EventImportModal from "@/components/EventImportModal.vue";
const workspace = ref(null),
  error = ref(""),
  editor = ref(null),
  router = useRouter();
async function load() {
  try {
    workspace.value = await loadEventWorkspace();
    error.value = "";
  } catch (e) {
    error.value = e.message;
  }
}
function canLeave() {
  if (editor.value?.isBusy()) return false;
  return (
    !editor.value?.hasUnsaved() ||
    window.confirm("尚有未导入的内容，确定离开并丢弃吗？")
  );
}
onBeforeRouteLeave(canLeave);
function unload(e) {
  if (editor.value?.hasUnsaved() || editor.value?.isBusy()) {
    e.preventDefault();
    e.returnValue = "";
  }
}
onMounted(() => {
  load();
  window.addEventListener("beforeunload", unload);
});
onUnmounted(() => window.removeEventListener("beforeunload", unload));
</script>
<template>
  <section class="import-route">
    <header class="editorial-heading">
      <p>CONTENT / IMPORT</p>
      <h1>批量导入<span>Import studio.</span></h1>
      <p>给每一条日程，留出从容编辑的空间。</p>
    </header>
    <p v-if="error" role="alert">
      {{ error }} <button class="btn-secondary" @click="load">重试</button>
    </p>
    <EventImportModal
      v-if="workspace"
      ref="editor"
      full-page
      :workspace="workspace"
      @close="router.push('/events')"
      @imported="load"
      @saved="load"
    />
    <p v-if="!workspace && !error">正在加载导入工作区…</p>
  </section>
</template>
