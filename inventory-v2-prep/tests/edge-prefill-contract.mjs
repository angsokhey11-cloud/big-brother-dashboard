// Run on separately retrieved Edge Function source with Node 24.
// No credentials, live network or actual persistent database.
import {stripTypeScriptTypes} from 'node:module';
import fs from 'node:fs';
import path from 'node:path';
import assert from 'node:assert/strict';
import vm from 'node:vm';
for (const [prefix,slug] of [['AL','stock-allocation'],['BT','batch-transfer'],['BS','back-sale']]){
 const source=fs.readFileSync(path.join(process.argv[2],'bb-'+slug+'-prefill.ts'),'utf8');
 const code=stripTypeScriptTypes(source.replace(/^import .*withSupabase.*$/m,'').replace('export default','globalThis.edge='));
 const sandbox={Response,withSupabase:(config,fn)=>{assert.equal(config.auth,'user');return fn}};
 vm.runInNewContext(code,sandbox);
 const data=new Map(),profile={user:{userId:'test'},locations:[{locationCode:'L'}],staff:{staffId:'CURRENT'}};
 const db={from(table){
  assert.ok(['stock_batches','bb_stock_allocation_prefills'].includes(table));
  let filter={},del=false;
  const rows=()=>[...data.values()].filter(x=>Object.entries(filter).every(([k,v])=>x[k]===v));
  return {select(){if(!del)return this;const result=rows();for(const row of result)data.delete(row.allocation_id);return {data:result}},
   eq(k,v){filter[k]=v;return this},maybeSingle(){return {data:table==='stock_batches'?{status:'Open',location_code:'L',salesman_staff_id:'OLD',driver_staff_id:'OLD2'}:rows()[0]}},
   upsert(row){data.set(row.allocation_id,row);return {}},delete(){del=true;return this},
   like(){return this},is(){return this},order(){return this},limit(){return {data:rows()}}};
 }};
 const ctx={supabase:{rpc:async name=>{assert.equal(name,'bb_current_access_profile');return {data:profile}}},supabaseAdmin:db};
 const id=prefix+'-1234567890123',allocation={id,sourceBatchId:'B1',locationCode:'L',fields:{location:'L',salesman:'S',driver1:'D'},expirySource:prefix==='AL'?'W:L':'B:B1',items:[{code:'A',qty:3,expiryParts:[{qty:2,expiryDate:'2027-01-13'},{qty:1,expiryDate:'unknown'}]}]};
 const call=action=>sandbox.edge.fetch(new Request('https://offline.invalid',{method:'POST',body:JSON.stringify({action,allocation,allocation_id:id})}),ctx);
 assert.equal((await call('save')).status,200);
 const list=await (await call('list')).json(),preview=(list.transfers||list.allocations)[0].payload;
 assert.deepEqual(preview.items,allocation.items);
 profile.locations=[];assert.equal((await call('consume')).status,403);assert.equal(data.size,1);
 profile.locations=[{locationCode:'L'}];
 const replies=await Promise.all([call('consume'),call('consume')]);
 assert.deepEqual(replies.map(x=>x.status).sort(),[200,409]);
 const winner=await replies.find(x=>x.ok).json();
 assert.deepEqual(winner.transfer||winner.allocation,preview);assert.equal(data.size,0);
 console.log('PASS',slug,'expiry payload, unauthorized location refusal, single consumption');
}
