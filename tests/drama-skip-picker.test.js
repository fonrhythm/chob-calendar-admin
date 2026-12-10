import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import vm from 'node:vm';
import {generateSchedule} from '../src/drama/schedule.js';
const drama={id:'d',titleEn:'Example',types:[]};
const rule={id:'r',platformId:'p',premiere:'2026-12-09',time:'20:00',timezone:'Asia/Bangkok',weekdays:[3,4],totalEpisodes:6};
test('one missed release and an entire week delay episode numbers without dropping episodes',()=>{
 const rows=generateSchedule(drama,{...rule,skipDates:['2026-12-16','2026-12-21','2026-12-22','2026-12-23','2026-12-24','2026-12-25','2026-12-26','2026-12-27']});
 assert.deepEqual(rows.map(r=>[r.date,r.episode]),[['2026-12-09',1],['2026-12-10',2],['2026-12-17',3],['2026-12-30',4],['2026-12-31',5],['2027-01-06',6]]);
});
test('date controls add one day or Monday-Sunday week, deduplicate and remove independently',()=>{
 const s=fs.readFileSync(new URL('../src/drama/DramaWeekdaysEditor.vue',import.meta.url),'utf8');
 const body=s.slice(s.indexOf('function addSkip'),s.indexOf("const props=defineProps"));
 const ctx={skipDate:{value:'2026-12-16'},props:{modelValue:{...rule}},emit:(_,value)=>ctx.props.modelValue=value};vm.createContext(ctx);vm.runInContext(body,ctx);
 ctx.addSkip(false);assert.deepEqual([...ctx.props.modelValue.skipDates],['2026-12-16']);
 ctx.skipDate.value='2026-12-23';ctx.addSkip(true);assert.equal(ctx.props.modelValue.skipDates.length,8);
 ctx.skipDate.value='2026-12-23';ctx.addSkip(true);assert.equal(ctx.props.modelValue.skipDates.length,8);
 ctx.removeSkip('2026-12-24');assert.equal(ctx.props.modelValue.skipDates.length,7);assert.deepEqual([...ctx.props.modelValue.weekdays],[3,4]);
});
