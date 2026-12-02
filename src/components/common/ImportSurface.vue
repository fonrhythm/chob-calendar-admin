<script setup>
import ModalShell from "./ModalShell.vue";
defineProps({ fullPage: Boolean, title: String, busy: Boolean });
defineEmits(["close"]);
</script>
<template>
  <section v-if="fullPage" class="import-page-surface"><slot /></section>
  <ModalShell v-else :title="title" :busy="busy" @close="$emit('close')"
    ><slot
  /></ModalShell>
</template>
