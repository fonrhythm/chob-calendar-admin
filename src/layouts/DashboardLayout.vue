<script setup>
import {canEdit,canReview,canInvite} from '@/lib/access';
import SubmissionReminder from "@/components/SubmissionReminder.vue";
import { computed, ref, watch } from "vue";
import { useRouter, useRoute } from "vue-router";
import { useAuthStore } from "@/stores/authStore";
const auth = useAuthStore(),
  router = useRouter(),
  route = useRoute(),
  open = ref(false);
const roles = {
  admin: "管理员",
  official_account: "合作伙伴",
  company_staff: "伙伴成员",
  collaborator_fan: "协作编辑",
};
const items = computed(() => [
  { path: "/", label: "概览" },
  ...(canEdit(auth.userProfile?.role)
    ? [{ path: "/artists", label: "艺人 / CP资料库" }]
    : []),
  ...(canEdit(auth.userProfile?.role)
    ? [
        { path: "/events", label: "活动管理" },
        { path: "/import", label: "批量导入" },
        { path: "/tasks", label: "事项预览" },
        {path:'/events/diagnostics',label:'数据异常'},
        {path:'/events/duplicates',label:'相似活动'},
        {path:'/events/ignored',label:'已忽略'},
        {path:'/events/trash',label:'回收站'},
      ]
    : []),
  ...(canEdit(auth.userProfile?.role)?[{path:'/drama',label:'剧集管理'}]:[]),
  ...(canReview(auth.userProfile?.role)?[{path:'/submissions',label:'活动投稿'},{path:'/drama-submissions',label:'剧集投稿与纠错'}]:[]),
  ...(canInvite(auth.userProfile?.role)?[{path:'/team',label:'邀请与我的成员'}]:[]),
  ...(auth.userProfile?.role === "admin"
    ? [
        { path: "/submission-events", label: "投稿活动管理" },
        {path:"/image-issues",label:"图片异常"},
        { path: "/analytics", label: "数据统计与分析" },
        { path: "/community", label: "消息与核实" },
        { path: "/announcements", label: "消息/公告管理" },
        { path: "/logs", label: "操作记录" },
        { path: "/members", label: "用户管理" },
        { path: "/users", label: "后台成员" },
      ]
    : []),
  { path: "/profile", label: "账号资料" },
]);
watch(
  () => route.fullPath,
  () => {
    open.value = false;
  },
);
const groups = computed(() =>
  [
    { label: "内容管理", path: "/events", paths: ["/events", "/import", "/tasks", "/events/diagnostics", "/events/duplicates", "/events/ignored", "/events/trash", "/drama", "/image-issues"] },
    { label: "投稿与纠错", path: "/submissions", paths: ["/submissions","/submission-events","/drama-submissions","/community"] },
    { label: "资料库", path: "/artists", paths: ["/artists"] },
    {
      label: "消息与数据",
      path: "/submissions",
      paths: [

        "/announcements",
        "/analytics",
      ],
    },
    {
      label: auth.userProfile?.role==='admin'?"系统":canInvite(auth.userProfile?.role)?"我的协作":"我的账号",
      path: "/profile",
      paths: ["/logs", "/members", "/users", "/team", "/profile"],
    },
  ]
    .map((g) => ({
      ...g,
      links: items.value.filter((i) => g.paths.includes(i.path)),
    }))
    .filter((g) => g.links.length),
);
const currentGroup = computed(() =>
  groups.value.find((g) => g.paths.includes(route.path)),
);
const secondaryLinks=computed(()=>currentGroup.value?.label==='内容管理'?currentGroup.value.links.filter(i=>['/events','/drama','/image-issues'].includes(i.path)).map(i=>({...i,label:i.path==='/events'?'活动':i.path==='/drama'?'剧集':i.label})):currentGroup.value?.label==='投稿与纠错'?currentGroup.value.links.filter(i=>i.path!=='/submission-events'):currentGroup.value?.links||[]);
const detailLinks=computed(()=>currentGroup.value?.label==='内容管理'&&!['/drama','/image-issues'].includes(route.path)?currentGroup.value.links.filter(i=>!['/drama','/image-issues'].includes(i.path)):currentGroup.value?.label==='投稿与纠错'&&['/submissions','/submission-events'].includes(route.path)?currentGroup.value.links.filter(i=>['/submissions','/submission-events'].includes(i.path)):[]);
const menuButton = ref(null);
function closeMenu() {
  open.value = false;
  menuButton.value?.focus();
}
async function logout() {
  if ((await auth.logout()).success) router.replace("/login");
}
</script>
<template>
  <div class="admin-shell" @keydown.esc="closeMenu">
    <a href="#workspace" class="skip-link">跳到工作区</a>
    <header class="studio-header">
      <router-link to="/" class="studio-brand" aria-label="CHOB 后台首页"
        >CHOB<span>.</span><small>CALENDAR / STUDIO</small></router-link
      >
      <nav class="studio-primary" aria-label="主导航">
        <router-link
          to="/"
          :aria-current="route.path === '/' ? 'page' : undefined"
          >概览</router-link
        ><router-link
          v-for="group in groups"
          :key="group.label"
          :to="group.links[0].path"
          :aria-current="currentGroup === group ? 'page' : undefined"
          >{{ group.label }}</router-link
        >
      </nav>
      <div class="studio-account">
        <router-link to="/profile" class="account-name">{{
          auth.userProfile?.nickname || roles[auth.userProfile?.role]
        }}</router-link
        ><button
          ref="menuButton"
          class="menu-toggle"
          aria-controls="studio-menu"
          :aria-expanded="open"
          :aria-label="open ? '关闭完整菜单' : '打开完整菜单'"
          @click="open = !open"
        >
          <span></span><span></span>
        </button>
      </div>
    </header>
    <div v-if="open" class="menu-backdrop" @click.self="closeMenu">
      <nav id="studio-menu" class="studio-menu" aria-label="完整功能菜单">
        <header>
          <span>所有工作区</span
          ><button @click="closeMenu" aria-label="关闭菜单">×</button>
        </header>
        <div class="menu-grid">
          <section v-for="group in groups" :key="group.label">
            <h2>{{ group.label }}</h2>
            <router-link
              v-for="item in group.links"
              :key="item.path"
              :to="item.path"
              :aria-current="route.path === item.path ? 'page' : undefined"
              >{{ item.label }}</router-link
            >
          </section>
        </div>
        <footer>
          <span>{{ roles[auth.userProfile?.role] }}</span
          ><button :disabled="auth.loading" @click="logout">退出登录</button>
        </footer>
        <p v-if="auth.error" role="alert">{{ auth.error }}</p>
      </nav>
    </div>
    <div v-if="currentGroup" class="studio-subnav">
      <span>{{ currentGroup.label }}</span>
      <nav aria-label="当前分类">
        <router-link
          v-for="item in secondaryLinks"
          :key="item.path"
          :to="item.path"
          :aria-current="route.path === item.path ? 'page' : undefined"
          >{{ item.label }}</router-link
        >
      </nav>
    </div>
<nav v-if="detailLinks.length" class="studio-subnav" aria-label="内容工作区"><router-link v-for="item in detailLinks" :key="item.path" :to="item.path" :aria-current="route.path===item.path?'page':undefined">{{item.label}}</router-link></nav>
    <main id="workspace" class="studio-main" tabindex="-1">
      <SubmissionReminder
        v-if="canReview(auth.userProfile?.role)"
      /><router-view :key="route.name" />
    </main>
    <footer class="studio-footer">
      <span>CHOB CALENDAR</span><span>把每一场期待，妥善安排。</span>
    </footer>
  </div>
</template>
