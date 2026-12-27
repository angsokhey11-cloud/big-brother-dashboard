import assert from 'node:assert/strict';
import fs from 'node:fs';
import vm from 'node:vm';
import path from 'node:path';
const dir=process.argv[2];if(!dir)throw Error('Pass patched source directory');
const source=file=>fs.readFileSync(path.join(dir,file),'utf8');
const extract=(s,a,b)=>{const start=s.indexOf(a),end=s.indexOf(b,start+1);assert.ok(start>=0&&end>start,a);return s.slice(start,end)};
class Field{
 constructor(){this.value='';this.hidden=false;this.textContent='';this.style={};this.dataset={};this.attributes={};}
 focus(){} select(){} removeAttribute(k){delete this.attributes[k];if(k==='max')delete this.max}
 setAttribute(k,v){this.attributes[k]=v}
 setCustomValidity(v){this.error=v}
}
let mode='STAFF_ALLOWANCE',version=2,scope='W:P',status='';
const m=vm.createContext({window:{}});vm.runInContext(source('stock-quantity-picker.js'),m);
const picker=m.window.BBStockQuantityPicker.create({version:()=>version,movement:()=>mode,damageSource:()=> 'WAREHOUSE',scope:()=>scope,day:()=> '2026-12-27',readyVersion:async()=>{},load:async()=>({A:{inventoryCostVersion:2,quantity:5,lots:[{expiryDate:'2027-01-01',qty:5}]},Z:{inventoryCostVersion:2,quantity:2,lots:[{expiryDate:'unknown',qty:2}]}})});
await picker.prepare();
for(const file of ['mobile.html','desktop-keyin-parity-v1.js']){
 let s=source(file),fields=new Map(),items=[],rows=[{productCode:'A',productName:'Milk',unit:'pcs'},{productCode:'Z',productName:'Zero only legacy',unit:'pcs'}];
 const $=id=>{if(!fields.has(id))fields.set(id,new Field());return fields.get(id)};
 const window={BBUnifiedStockPicker:picker,flowAvailable:(p,z)=>'Purchased '+p+' · Zero-Cost '+z};
 const ctx=vm.createContext({window,$,items,activeProduct:null,activeQtyToken:null,movement:()=>mode,damageMode:()=> 'WAREHOUSE',clean:v=>String(v??'').trim(),number:v=>Number(v)||0,fmtQty:v=>String(v),purchasedAvailable:()=>3,zeroAvailable:()=>2,physicalAvailable:()=>0,EPS:1e-6,
  baseMobilePool:()=>rows,defaultProductCompare:()=>0,bbDamagedSourceAvailable:()=>2,openBatchSourceActive:()=>false,
  setStatus:t=>status=t,clearProductSearch(){},renderItems(){},updatePreview(){},syncAllV2(){},setTimeout(){}});
 vm.runInContext(extract(s,'function mobilePool(){','function installProductUi(){'),ctx);
 vm.runInContext(extract(s,'function openQtyModal(product){',file==='mobile.html'?'function clearManualItemsForContext(){':'// The existing warehouse Select buttons'),ctx);
 assert.equal(ctx.mobilePool().length,2,'Canonical stock, not legacy cost-class filtering');
 for(const product of rows){
  ctx.activeProduct=product;ctx.openQtyModal(product);
  assert.equal($('bbMobileSingleQtyWrap').hidden,false);assert.equal($('bbMobilePurchasedQtyWrap').hidden,true);assert.equal($('bbMobileZeroQtyWrap').hidden,true);
  assert.match($('bbMobileQtyAvailability').textContent,/^Available /);
  $('bbMobileQtyInput').value='1.25';ctx.confirmProductQty();
 }
 assert.equal(items.length,2);assert.equal(items[1].qty,1.25);assert.equal(items[1].productCode,'Z');assert.ok(!('purchasedQty' in items[1]));assert.ok(!('zeroCostQty' in items[1]));
 ctx.activeProduct=rows[0];ctx.openQtyModal(rows[0]);$('bbMobileQtyInput').value='6';ctx.confirmProductQty();assert.match(status,/exceeds/);assert.equal(items.length,2);
 scope='B:OTHER';$('bbMobileQtyInput').value='1';ctx.confirmProductQty();assert.match(status,/source changed/);assert.equal(items.length,2);
 scope='W:P';version=1;items.length=0;ctx.activeProduct=rows[0];ctx.openQtyModal(rows[0]);
 assert.equal($('bbMobileSingleQtyWrap').hidden,true);assert.equal($('bbMobilePurchasedQtyWrap').hidden,false);assert.equal($('bbMobileZeroQtyWrap').hidden,false);
 $('bbMobilePurchasedQty').value='1';$('bbMobileZeroQty').value='2';ctx.confirmProductQty();assert.equal(items[0].qty,3);assert.equal(items[0].purchasedQty,1);assert.equal(items[0].zeroCostQty,2);
 version=2;await picker.prepare();
}
const script=source('batch-v2-stock-guard.js');
mode='BATCH_STOCK';scope='B:B1';await picker.prepare();
const data=[{productCode:'A',productName:'Milk',unit:'pcs',qty:2}];
const htmlHeader={innerHTML:''},htmlBody={innerHTML:''};
const tableCtx=vm.createContext({window:{BBUnifiedStockPicker:picker},document:{getElementById:()=>htmlBody},items:data,movementType:mode,tableHeader:()=>htmlHeader,saveOriginalHeader(){},isBatchTransferSource:()=>true,isNewBatchStock:()=>true,
 h:v=>String(v),s:v=>String(v??''),n:v=>Number(v)||0,updatePreview(){},selectedTransferSourceBatch:()=>({batchId:'B1'}),originalBuildPayload:()=>({sellingDateFrom:'2026-12-27'})});
vm.runInContext(extract(script,'function renderUnifiedMovement(){','function renderBatchHeader(){'),tableCtx);
tableCtx.renderUnifiedMovement();assert.match(htmlHeader.innerHTML,/>Qty</);assert.doesNotMatch(htmlHeader.innerHTML,/Purchased|Zero-Cost/);
assert.match(htmlBody.innerHTML,/bb-unified-quantity-input/);assert.match(htmlBody.innerHTML,/Source Batch → New Batch/);
const input=new Field();input.value='3.5';tableCtx.window.bbUnifiedEditQty(0,input);assert.equal(data[0].qty,3.5);assert.equal(input.error,'');
input.value='9';tableCtx.window.bbUnifiedEditQty(0,input);assert.equal(data[0].qty,3.5);assert.match(input.error,/exceeds/);
vm.runInContext(extract(script,'window.buildPayload =','/* ============================================================\n   MODE'),tableCtx);
let d=tableCtx.window.buildPayload();assert.equal(d.items[0].qty,3.5);assert.ok(!('purchasedQty' in d.items[0]));assert.equal(d.sourceBatchId,'B1');assert.equal(d.stockSource,'OPEN_BATCH');
version=1;data[0].purchasedQty=1;data[0].zeroCostQty=2;d=tableCtx.window.buildPayload();assert.equal(d.items[0].qty,3);assert.equal(d.items[0].zeroCostQty,2);
version=2;mode='BACK_SALE';tableCtx.movementType=mode;await picker.prepare();tableCtx.renderUnifiedMovement();assert.match(htmlBody.innerHTML,/Batch → Warehouse/);
const validationCtx=vm.createContext({window:{BBUnifiedStockPicker:picker,validate:()=>''},document:{createElement:()=>new Field(),head:{appendChild(){}},readyState:'loading',addEventListener(){}}});
vm.runInContext(source('back-sale-source-selector-v1.js'),validationCtx);
assert.equal(validationCtx.window.validate({movementType:'BACK_SALE',items:[{productCode:'A',qty:1}]}),'');
version=1;assert.match(validationCtx.window.validate({movementType:'BACK_SALE',items:[{productCode:'A',qty:1}]}),/Purchased and Zero-Cost/);
console.log('Actual desktop/mobile picker, quantity-table editor, batch source metadata and legacy Back Sale validation passed');
