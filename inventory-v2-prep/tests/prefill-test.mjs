import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import vm from 'node:vm';
const root=process.argv[2],mgmt=path.join(root,'big-brother-stock-managemenet'),plan=path.join(root,'big-brother-stock-allocation');
const text=(p,d=mgmt)=>fs.readFileSync(path.join(d,p),'utf8');
let version=2,clears=0,loads=0;
const data={A:{inventoryCostVersion:2,quantity:9,purchased:2,zero:7,lots:[{expiryDate:'2027-01-13',qty:4},{expiryDate:'unknown',qty:5}]}};
const window={BBInventoryV2:{ready:async()=>version===2,clear:()=>clears++,plan:async()=>{loads++;return data}}};
const ctx=vm.createContext({window,Intl,Date,console});
for(const f of ['expiry-lots.js','unified-prefill.js'])vm.runInContext(text(f),ctx,{filename:f});
const helper=window.BBUnifiedPrefill,products=[{productCode:'A',productName:'Milk',unit:'PCS'}],scope='B:B1',day='2026-12-27';
const record={expirySource:scope,items:[{code:'A',qty:9,expiryParts:[{expiryDate:'2027-01-13',qty:4},{expiryDate:'unknown',qty:5}]}]};
const clone=x=>JSON.parse(JSON.stringify(x));
const check=(r=record,s=scope,m='FEFO',d=day)=>helper.check(r,s,m,d,products);
const rows=await check();
assert.equal(rows[0].qty,9);assert.equal(rows[0].availableBefore,9);assert.equal(rows[0].expiryParts.length,2);
assert.ok(!('purchasedQty' in rows[0])&&!('zeroCostQty' in rows[0]));
assert.equal(loads,1);assert.equal(clears,1);
await assert.rejects(check(record,'B:OTHER'),/source changed/);
let bad=clone(record);bad.items[0].expiryParts[0].qty=5;await assert.rejects(check(bad),/expiry quantities/);
bad=clone(record);bad.items[0].qty=10;bad.items[0].expiryParts[0].qty=5;await assert.rejects(check(bad),/balance exceeded/);
await assert.rejects(check(record,scope,'FEFO','2027-01-14'),/Expired/);
bad=clone(record);bad.items[0].expiryParts[0].expiryDate='2027-02-31';await assert.rejects(check(bad),/Invalid expiry/);
bad=clone(record);bad.items[0].expiryParts[1]={expiryDate:'2027-02-15',qty:5,manual:true};await assert.rejects(check(bad),/actual expiry/);assert.equal((await check(bad,scope,'LEFO'))[0].qty,9);
helper.assertClaim(record,{items:record.items,expirySource:scope});
assert.throws(()=>helper.assertClaim(record,bad),/changed during import/);
version=1;assert.equal(await check(),null);
for(const f of ['stock-allocation-prefill-v1.js','batch-transfer-prefill-v1.js','back-sale-prefill-v1.js']){
 const src=text(f);new vm.Script(src,{filename:f});
 assert.ok(src.indexOf('BBUnifiedPrefill.check')<src.indexOf("('consume'"),f+' must validate before consuming');
 assert.ok(src.includes('BBUnifiedPrefill.assertClaim'),f);
}
for(const f of ['index.html','mobile.html']){
 const src=text(f);assert.ok(src.indexOf('unified-prefill.js?v=20261227-prefillv2')<src.indexOf('stock-allocation-prefill-v1.js?v=20261227-prefillv2'));
 for(const match of src.matchAll(/<script\b[^>]*>([\s\S]*?)<\/script>/gi))new vm.Script(match[1],{filename:f});
}
const planner=text('batch-transfer.html',plan);assert.ok(!planner.includes('Purchased / Zero-Cost is decided')&&!planner.includes("' (Purchased '"));for(const m of planner.matchAll(/<script\b[^>]*>([\s\S]*?)<\/script>/gi))new vm.Script(m[1]);
console.log('PASS canonical prefill validation, date/quantity/claim rejection, legacy fallback, and exact desktop/mobile loader patches');
