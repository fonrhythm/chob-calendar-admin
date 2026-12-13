<script setup>
import {computed} from 'vue';
const props=defineProps({modelValue:{type:String,default:''}}),emit=defineEmits(['update:modelValue']);
const options=[['ACTOR','演员'],['SINGER','歌手'],['BL','泰腐'],['GL','泰百'],['IDOL','男女团（唱跳偶像）'],['GROUP','音乐组合'],['BAND','乐队'],['OTHER','其他']];
const selected=computed(()=>[...new Set(props.modelValue.split(/[;；,，、\n]+/).map(s=>s.trim().toUpperCase()).filter(Boolean))]);
const unknown=computed(()=>selected.value.filter(v=>!options.some(([code])=>code===v)));
const label=computed(()=>selected.value.map(v=>options.find(([code])=>code===v)?.[1]||v).join('、')||'请选择艺人类别（可多选）');
function toggle(code){emit('update:modelValue',(selected.value.includes(code)?selected.value.filter(v=>v!==code):[...selected.value,code]).join('; '));}
</script>
<template><details class="category-picker"><summary>{{label}} <span aria-hidden="true">▾</span></summary><div class="category-options" role="group" aria-label="艺人类别"><label v-for="[code,name] in options" :key="code"><input type="checkbox" :checked="selected.includes(code)" @change="toggle(code)">{{name}} <small>{{code}}</small></label><label v-for="code in unknown" :key="code"><input type="checkbox" checked @change="toggle(code)">旧类别：{{code}}（可取消）</label></div></details></template>
<style scoped>.category-picker{position:relative;margin-top:6px}.category-picker summary{display:flex;justify-content:space-between;gap:16px;border:1px solid var(--admin-line);border-radius:8px;padding:10px 12px;cursor:pointer;list-style:none;background:var(--admin-panel);color:var(--admin-text)}.category-options{position:absolute;z-index:40;top:100%;width:100%;max-height:320px;overflow:auto;background:var(--admin-panel);color:var(--admin-text);border:1px solid var(--admin-line);border-radius:8px;padding:10px;box-shadow:0 10px 24px #0002}.category-options label{display:flex;align-items:center;gap:10px;min-height:40px;font-weight:400}.category-options small{margin-left:auto;color:var(--admin-muted)}.category-options input{width:16px;height:16px}</style>
