<script setup>
import { computed, onMounted, ref } from 'vue';
import { supabase } from '@/config/supabase';

const accounts = ref([]);
const loading = ref(false);
const busyId = ref('');
const error = ref('');
const message = ref('');
const statusLabels = {
  pending: '待审核',
  approved: '已通过',
  rejected: '未通过',
  revoked: '已撤销',
};
const search=ref(''),roleFilter=ref('');
const roles={admin:'管理员',official_account:'官方账号',company_staff:'公司员工',collaborator_fan:'粉丝协作者'};
const drafts=ref({});
const visible=computed(()=>accounts.value.filter(a=>(!roleFilter.value||a.role===roleFilter.value)&&[a.email,a.nickname].join(' ').toLowerCase().includes(search.value.trim().toLowerCase())));
async function changeRole(account){const role=drafts.value[account.id];if(!role||role===account.role||busyId.value)return;if(!confirm(`将 ${account.email} 从${roles[account.role]}改为${roles[role]}？身份修改不会自动批准后台访问。`))return;busyId.value=account.id;error.value='';try{const {error:problem}=await supabase.rpc('chob_admin_set_identity',{target_user_id:account.id,new_role:role,expected_role:account.role});if(problem)throw problem;await load();message.value='身份已更新';}catch(e){error.value=e.message}finally{busyId.value=''}}
const pendingCount = computed(() => visible.value.filter((account) => account.backend_review_status === 'pending').length);

async function load() {
  loading.value = true;
  error.value = '';
  const { data, error: problem } = await supabase.from('users')
    .select('id,email,nickname,role,email_verified,is_active,backend_approved,backend_review_status,backend_access_requested')
    .order('email');
  if (problem) error.value = problem.code === '42703' || problem.code === 'PGRST204'
    ? '请先在 Supabase 执行 018_backend_access_approval.sql。'
    : problem.message;
  else accounts.value = data || [];
  loading.value = false;
}
async function review(account, decision) {
  if (busyId.value) return;
  if (decision !== 'approved' && !window.confirm(`确定${decision === 'rejected' ? '拒绝' : '撤销'} ${account.email} 的后台访问权限？`)) return;
  busyId.value = account.id;
  error.value = '';
  message.value = '';
  try {
    const { error: problem } = await supabase.rpc('chob_review_backend_user', {
      target_user_id: account.id,
      decision,
    });
    if (problem) throw problem;
    message.value = `已${decision === 'approved' ? '批准' : decision === 'rejected' ? '拒绝' : '撤销'} ${account.email} 的后台访问。`;
    await load();
  } catch (problem) {
    error.value = problem.code === 'PGRST202'
      ? '请先在 Supabase 执行 018_backend_access_approval.sql。'
      : problem.message;
  } finally {
    busyId.value = '';
  }
}
onMounted(load);
</script>

<template>
  <section class="space-y-5">
    <header class="flex flex-wrap items-center justify-between gap-3">
      <div>
        <h1 class="text-2xl font-bold">后台成员</h1>
        <p class="text-gray-500 mt-1">管理账号身份及后台访问，二者分别设置。待审核 {{ pendingCount }} 人。</p>
      </div>
      <button class="btn-secondary" :disabled="loading" @click="load">刷新</button>
    </header>
    <p v-if="error" role="alert" class="bg-red-50 text-red-700 rounded-lg p-3">{{ error }}</p>
    <p v-if="message" role="status" class="bg-green-50 text-green-800 rounded-lg p-3">{{ message }}</p>
    <div class="flex flex-wrap gap-3"><input v-model="search" class="input-field" placeholder="搜索邮箱或昵称"><select v-model="roleFilter" class="input-field"><option value="">全部身份</option><option v-for="(label,key) in roles" :key="key" :value="key">{{label}}</option></select></div><p v-if="loading">正在读取账号…</p>
    <div v-else class="space-y-3">
      <article v-for="account in visible" :key="account.id" class="bg-white rounded-xl border p-4 flex flex-wrap justify-between gap-3">
        <div>
          <h2 class="font-semibold break-all">{{ account.email }}</h2>
          <p class="text-sm text-gray-500">{{ account.nickname || '未填写昵称' }} · {{ statusLabels[account.backend_review_status] || '待审核' }} · {{roles[account.role]||account.role}} · {{ account.email_verified ? '邮箱已验证' : '邮箱未验证' }}</p>
        </div>
        <div class="flex flex-wrap gap-2 items-center"><select :value="drafts[account.id]||account.role" @change="drafts[account.id]=$event.target.value" class="input-field" :aria-label="'调整 '+account.email+' 身份'"><option v-for="(label,key) in roles" :key="key" :value="key">{{label}}</option></select><button class="btn-secondary" :disabled="!!busyId||!drafts[account.id]||drafts[account.id]===account.role" @click="changeRole(account)">保存身份</button>
          <button v-if="!account.backend_approved" class="btn-primary" :disabled="!!busyId" @click="review(account, 'approved')">批准后台访问</button>
          <button v-if="account.backend_review_status === 'pending'" class="btn-secondary" :disabled="!!busyId" @click="review(account, 'rejected')">拒绝</button>
          <button v-if="account.backend_approved" class="btn-secondary text-red-700" :disabled="!!busyId" @click="review(account, 'revoked')">撤销权限</button>
        </div>
      </article>
      <p v-if="!visible.length" class="text-gray-500">暂无匹配账号。</p>
    </div>
    <p class="text-sm text-gray-500">管理员拥有管理权限；获批粉丝协作者可处理活动、事项及资料库页面。官方账号和公司员工当前仅保留身份，编辑范围尚未开放。修改自己或移除最后一位有效管理员会被拒绝。</p>
  </section>
</template>
