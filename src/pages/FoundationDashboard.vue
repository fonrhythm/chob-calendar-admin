<script setup>
import { computed } from "vue";
import { useAuthStore } from "@/stores/authStore";
const auth = useAuthStore();
const links = computed(() => [
  ...(["admin", "collaborator_fan"].includes(auth.userProfile?.role)
    ? [
        {
          path: "/events",
          en: "01 / SCHEDULE",
          title: "活动与事项",
          text: "维护日程、安排系列场次，管理每一次见面的细节。",
        },
        {
          path: "/import",
          en: "02 / IMPORT",
          title: "批量导入",
          text: "上传、校验、逐行编辑，在宽敞的工作区完成导入。",
        },
        {
          path: "/artists",
          en: "03 / ARTISTS",
          title: "艺人资料库",
          text: "管理艺人、组合与 CP，建立准确的关联。",
        },
      ]
    : []),
  ...(auth.userProfile?.role === "admin"
    ? [
        {
          path: "/drama",
          en: "04 / DRAMA",
          title: "剧集管理",
          text: "整理剧集资料、播出安排与平台信息。",
        },
        {
          path: "/submissions",
          en: "05 / REVIEW",
          title: "审核与核实",
          text: "处理投稿、回复反馈，让有价值的信息及时到达。",
        },
        {
          path: "/analytics",
          en: "06 / INSIGHTS",
          title: "数据与分析",
          text: "查看运营数据，了解内容覆盖与使用情况。",
        },
      ]
    : []),
]);
</script>
<template>
  <section>
    <header class="editorial-heading">
      <p>CHOB / EDITORIAL WORKSPACE</p>
      <h1>从容安排，每一场期待。<span>Make room for more.</span></h1>
      <p>选择一个工作区，开始今天的整理。</p>
    </header>
    <div class="overview-links">
      <router-link
        v-for="item in links"
        :key="item.path"
        :to="item.path"
        class="overview-link"
        ><small>{{ item.en }}</small>
        <h2>{{ item.title }}</h2>
        <p>{{ item.text }}</p></router-link
      >
    </div>
    <router-link to="/profile" class="btn-secondary inline-block mt-8"
      >账号资料</router-link
    >
  </section>
</template>
