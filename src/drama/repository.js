export function createDramaRepository(client) {
 const check = result => {if(result.error)throw Error(result.error.message);return result.data;};
 async function rows(table){return check(await client.from(table).select('*'));}
 return {
  async reply(target,response,previous){if(!response.trim()||response.length>4000)throw Error('回复须为1–4000字');return check(await client.rpc('chob_reply_drama',{target,response:response.trim(),previous_reply:previous??null}));},
  async submissions(status='pending'){let query=client.from('drama_submissions').select('*');if(status!=='all')query=query.eq('status',status);return check(await query.order('created_at',{ascending:false}).limit(100));},
  async review(target,decision,drama=null,response=''){const payload=drama?JSON.parse(JSON.stringify(drama)):null;if(payload){delete payload._version;delete payload._draft;delete payload._reviewId;delete payload._owner;}return check(await client.rpc('chob_review_drama',{target,decision,response,approved_payload:payload,expected_version:drama?._version||0}));},
  async scheduleEvents(){return check(await client.from('events').select('id,title,date,status').in('status',['published','draft']).order('date',{ascending:false}).limit(500));},
  async load(){const [series,notices,events,platforms,drafts]=await Promise.all([rows('drama_series'),rows('drama_notices'),rows('drama_event_links'),rows('drama_platforms'),rows('drama_drafts')]);return {dramas:series.filter(r=>r.state!=='archived').map(r=>({...r.data,id:r.id,_version:r.version,_owner:r.created_by})),changes:notices.map(r=>r.change),events:events.map(r=>({...r.data,id:r.id,dramaId:r.series_id,_version:r.version,eventId:r.event_id})),platforms,drafts:drafts.map(r=>({...r.data,id:r.id,_draft:true})),artists:[]};},
  async save(drama){const payload=JSON.parse(JSON.stringify(drama));delete payload._version;delete payload._draft;delete payload._reviewId;delete payload._owner;return check(await client.rpc('chob_drama_save',{payload,expected_version:drama._version||0}));},
  async archive(ids){return check(await client.from('drama_series').update({state:'archived'}).in('id',ids));},
  async saveDraft(drama){return check(await client.from('drama_drafts').upsert({id:drama.id,data:JSON.parse(JSON.stringify(drama)),updated_at:new Date().toISOString()},{onConflict:'id'}));},
  async deleteDraft(id){return check(await client.from('drama_drafts').delete().eq('id',id));},
  async change(slot,form,version){return check(await client.rpc('chob_drama_change',{airing_id:slot.id,new_date:form.date,new_time:form.time,content:form.content,expected_version:version}));},
  async saveEvent(event){const data=JSON.parse(JSON.stringify(event));delete data._version;return check(await client.rpc('chob_save_drama_link',{payload:{id:event.id,series_id:event.dramaId,...(Object.hasOwn(event,'eventId')?{event_id:event.eventId||null}:{}),data},expected_version:event._version||0}));},
  async createPlatform(platform){return check(await client.from('drama_platforms').insert(platform).select().single());},
  async savePlatform(platform){return check(await client.from('drama_platforms').upsert(platform));}
 };
}
