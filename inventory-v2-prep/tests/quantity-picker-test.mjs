import assert from 'node:assert/strict';
import vm from 'node:vm';
import fs from 'node:fs';
import path from 'node:path';
const dir=process.argv[2]||new URL('../frontend/quantity-picker-patches/',import.meta.url).pathname;
const script=fs.readFileSync(path.join(dir,'stock-quantity-picker.js'),'utf8');
const context=vm.createContext({window:{}});vm.runInContext(script,context);
const {create}=context.window.BBStockQuantityPicker;
let version=2,movement='BATCH_STOCK',damage='WAREHOUSE',scope='W:P',day='2026-12-27',loads=0;
const stock=(qty,planLots)=>({inventoryCostVersion:2,quantity:qty,lots:planLots});
const plan={A:stock(9,[{expiryDate:'2026-12-01',qty:2},{expiryDate:'2027-01-01',qty:4},{expiryDate:'unknown',qty:3}]),Z:stock(2,[{expiryDate:'2027-02-01',qty:2}])};
const config={version:()=>version,movement:()=>movement,damageSource:()=>damage,scope:()=>scope,day:()=>day,readyVersion:async()=>{},load:async()=>{loads++;return plan}};
const picker=create(config);
assert.equal(await picker.prepare(),true);assert.equal(picker.available('A'),7);assert.equal(picker.available('Z'),2);
assert.equal(picker.read('A','7').qty,7);assert.throws(()=>picker.read('A',8),/exceeds/);
for(const invalid of [0,-1,NaN,Infinity,'',true,0.0000001])assert.throws(()=>picker.read('A',invalid));
assert.equal(picker.read('Z',1.25).qty,1.25);
const old=picker.token();scope='B:B1';assert.equal(picker.available('A'),0);assert.throws(()=>picker.read('A',1,old),/source changed/);
await picker.prepare();assert.notEqual(picker.token(),old);assert.throws(()=>picker.read('A',1,old),/source changed/);
assert.equal(loads,2);
day='2027-01-02';assert.equal(picker.available('A'),3);assert.throws(()=>picker.read('A',4),/exceeds/);day='2026-12-27';
for(const type of ['STAFF_ALLOWANCE','STOCK_DAMAGE','BACK_SALE']){
 movement=type;scope=type==='BACK_SALE'?'B:B1':'W:P';await picker.prepare();
 assert.equal(picker.available('A'),type==='BACK_SALE'?7:9);
}
movement='STOCK_DAMAGE';damage='BATCH';assert.equal(await picker.prepare(),false);
movement='DAMAGE_CLEAR';assert.equal(await picker.prepare(),false);
version=1;movement='BATCH_STOCK';assert.equal(await picker.prepare(),false);
version=2;scope='B:';await assert.rejects(picker.prepare(),/Select the stock source/);
scope='W:P';
for(const bad of [{A:{quantity:1,lots:[{expiryDate:'unknown',qty:1}]}},{A:stock(3,[{expiryDate:'unknown',qty:2}])},{A:stock(2,[{expiryDate:'unknown',qty:1},{expiryDate:'unknown',qty:1}])},{A:stock(1,[{expiryDate:'2027-02-30',qty:1}])}]){
 await assert.rejects(create({...config,load:async()=>bad}).prepare());
}
let release;const race=create({...config,load:()=>new Promise(r=>{release=r})});
const loading=race.prepare();await new Promise(r=>setImmediate(r));scope='B:B2';release(plan);
await assert.rejects(loading,/source changed/);assert.equal(race.token(),null);
scope='W:P';const refreshRace=create({...config,load:()=>new Promise(r=>{release=r})});
const inFlight=refreshRace.prepare();await new Promise(r=>setImmediate(r));refreshRace.clear();release(plan);await assert.rejects(inFlight,/source changed/);
console.log('Canonical quantity picker: eligible expiry, zero-only stock, fractional quantity, V1 fallback, invalid balances and stale source tests passed');
