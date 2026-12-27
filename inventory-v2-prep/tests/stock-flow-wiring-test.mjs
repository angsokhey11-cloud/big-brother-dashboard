/* Test the actual patched save wrappers in an isolated browser-like VM.
   Pass the directory containing patched stock-flow.js and its shared contract. */
import assert from 'node:assert/strict';
import vm from 'node:vm';
import fs from 'node:fs';
import path from 'node:path';
const dir=process.argv[2];
if(!dir)throw Error('Pass the patched Stock Flow directory');
const script=fs.readFileSync(path.join(dir,'stock-flow.js'),'utf8');
const start=script.indexOf('const base=window.buildPayload;');
const end=script.indexOf('let scheduled=false,observer;',start);
assert.ok(start>=0&&end>start);
const row={productCode:'A',qty:5};
let draft,version=2,error='',readCount=0,sent=[];
const ctx=vm.createContext({
 window:{
  buildPayload:()=>structuredClone(draft),validate:()=>error,buildSaveFingerprint:()=> 'legacy',
  apiPost:async()=>({legacy:true})
 },
 items:[row],get actor(){return {inventoryCostVersion:version}},unified:()=>version===2,
 usesExpiry:t=>t!=='PURCHASE'&&(version===2||!t.startsWith('CUSTOMER_BORROW')),
 isBatch:()=>false,state:new WeakMap(),source:()=> 'B:B1',
 parts:(_row,q)=>{readCount++;return [{expiryDate:'2027-01-01',qty:q}]},
 contexts:new Map(),lots:{clear(){}},rpc:async(name,args)=>{sent.push([name,structuredClone(args)]);return {success:true}},
 receipt:()=>{throw Error('Unexpected receipt')}
});
vm.runInContext(fs.readFileSync(path.join(dir,'stock-flow-contract.js'),'utf8'),ctx);
vm.runInContext(script.slice(start,end),ctx);
const w=ctx.window;
draft={movementType:'CUSTOMER_BORROW_CLEAR',borrowId:'L1',batchId:'B1',items:[{...row}]};
let d=w.buildPayload();
assert.equal(w.validate(d),'');assert.equal(readCount,1);const f=w.buildSaveFingerprint(d);
d.requestId='req-1';await w.apiPost('saveStockMovement',d);
assert.equal(readCount,1,'Do not recalculate expiry after assigning request ID');
assert.equal(sent[0][0],'bb_flow_save');assert.equal(sent[0][1].p_payload.items[0].expiryParts[0].qty,5);
assert.equal(w.buildSaveFingerprint(d),f);
d=w.buildPayload();assert.equal(w.validate(d),'');assert.equal(w.buildSaveFingerprint(d),f);
d.requestId='req-1';d.borrowId='L2';
await assert.rejects(w.apiPost('saveStockMovement',d),/changed/);
assert.equal(sent.length,1);
d=w.buildPayload();d.requestId='req-2';await assert.rejects(w.apiPost('saveStockMovement',d),/changed/);
error='Existing loan permission/limit error';d=w.buildPayload();assert.equal(w.validate(d),error);error='';
version=1;d=w.buildPayload();assert.equal(w.validate(d),'');d.requestId='legacy-1';await w.apiPost('saveStockMovement',d);
assert.ok(!('expiryParts' in sent.at(-1)[1].p_payload.items[0]));assert.equal(readCount,2);
assert.deepEqual(await w.apiPost('loadStock',{}),{legacy:true});
console.log('Actual Stock Flow save wrappers: legacy validation, stable retry and mutation rejection passed');
class Element{
 constructor(tag){this.tagName=tag;this.children=[];this.dataset={};this.value='';this.textContent='';}
 append(...children){this.children.push(...children)}
 replaceChildren(...children){this.children=children}
 setAttribute(){}
}
const lotContext=vm.createContext({window:{},document:{createElement:t=>new Element(t)}});
vm.runInContext(fs.readFileSync(path.join(dir,'expiry-lots.js'),'utf8'),lotContext);
const BBLots=lotContext.window.BBLots;
const sourcePlan={A:{inventoryCostVersion:2,quantity:7,lots:[{expiryDate:'2026-01-01',qty:3},{expiryDate:'2027-02-01',qty:4}]}};
const settle=()=>new Promise(resolve=>setImmediate(resolve));
const lots=BBLots.create(async()=>sourcePlan);
const config={src:'B:B1',code:'A',qty:()=>5,mode:'FEFO',day:()=> '2026-12-27',requireV2:true};
let editor=lots.mount(new Element('div'),config);await settle();
assert.throws(()=>editor.read(),/Allocate 5/);
editor=lots.mount(new Element('div'),{...config,allowExpired:true});await settle();
assert.deepEqual(JSON.parse(JSON.stringify(editor.read())),[{expiryDate:'2026-01-01',qty:3},{expiryDate:'2027-02-01',qty:2}]);
const fields=editor.body.children.flatMap(r=>r.children).filter(e=>e.tagName==='input');
assert.equal(fields[0].disabled,false,'Expired stock is selectable for authorized non-sale handling');
assert.match(editor.body.children[1].children[0].textContent,/expired/);
editor=BBLots.create(async()=>({A:{lots:sourcePlan.A.lots}})).mount(new Element('div'),config);await settle();
assert.throws(()=>editor.read(),/Review source dates/);
console.log('Actual expiry picker: stock issue blocks expired stock, permitted non-sale return supports expired stock, stale V1 plan rejected');
