// Run against the reconstructed candidate overlay (the repository directories
// holding the actual changed client files). No network, RPC or browser required.
import fs from 'node:fs';
import vm from 'node:vm';
import assert from 'node:assert/strict';
import path from 'node:path';
const root=process.argv[2];
if(!root) throw Error('Usage: node invoice-quantity-client-test.mjs <overlay-directory>');
const read=(repo,file)=>fs.readFileSync(path.join(root,repo,file),'utf8');
const normal=v=>JSON.parse(JSON.stringify(v));
const stub=()=>({value:'',style:{},dataset:{},classList:{add(){},remove(){},contains(){return false}},addEventListener(){},querySelector(){return null},querySelectorAll(){return []},appendChild(){},append(){},remove(){this.removed=true}});
const generator='big-brother-invoice-generator',reversal='big-brother-invoice-reversal';
{
 const direct=read(generator,'direct-sale-source-v1.js');
 const els=new Map(); let rows=[];
 const ctx={console,setTimeout(){},clearTimeout(){},CustomEvent:class{},alert(){throw Error('unexpected alert')},document:{
   readyState:'loading',getElementById(id){if(!els.has(id))els.set(id,stub());return els.get(id)},
   querySelectorAll(sel){return sel==='#productList .product'?rows:[]},addEventListener(){},head:stub(),createElement:stub
 },window:{dispatchEvent(){},addEventListener(){}}};
 ctx.globalThis=ctx;
 const harness=direct.replace(/\}\)\(\);\s*$/,`
 window.__test={seed(v,map){inventoryCostVersion=v;balanceLoaded=true;balanceMap.clear();for(const item of map)balanceMap.set(item.productCode,item);},renderPanel,syncSourceControls,applySourceAllocations,validateDirectSale};
 })();`);
 assert.notEqual(direct,harness);
 vm.runInNewContext(harness,ctx,{filename:'direct-sale-source-v1.js'});
 const t=ctx.window.__test;
 const q=stub();q.value='2';
 const title=stub(),available=stub(),totalLabel=stub(),controls=stub(),costCol=stub(),note=stub(),message=stub();
 const panel=stub();
 panel.querySelector=s=>({'.bb-ds-title':title,'.bb-ds-balance.total span':totalLabel,'.bb-ds-total-available':available,'.bb-ds-message':message}[s]||null);
 panel.querySelectorAll=()=>[controls,costCol,note];
 const row=stub();row.dataset={productCode:'P',product:'Milk',entryType:'EXACT',bbSellingFactor:'2'};
 row.querySelector=s=>s==='.bb-direct-source-panel'?panel:s==='.product-qty-input'?q:null;
 rows=[row];t.seed(2,[{productCode:'P',totalAvailable:5,purchasedAvailable:3,zeroCostAvailable:2}]);
 t.renderPanel(row);assert.equal(title.textContent,'Warehouse Stock');assert.equal(controls.style.display,'none');assert.equal(costCol.style.display,'none');
 assert.equal(available.textContent,'5');assert.equal(q.readOnly,false);assert.equal(t.validateDirectSale().ok,true);
 q.value='3';assert.equal(t.validateDirectSale().ok,false);
 q.value='1';rows=[row,row];assert.equal(t.validateDirectSale().ok,true);
 q.value='2';assert.equal(t.validateDirectSale().ok,false);
 const payload={items:[{lineId:'L',qty:2,stockAllocations:[{source:'ZERO_COST',qty:2}]}]};
 assert.deepEqual(normal(t.applySourceAllocations(payload)),{inventoryCostVersion:2,items:[{lineId:'L',qty:2}]});
 // V1 retains the old controls; V2 batch wrapper independently strips legacy splits.
 let called=0,version=2;
 ctx.window.BBDirectSaleSourceV1={costVersion:()=>version,refresh:async()=>{version=2}};
 els.get('batchNumber').value='BAT';
 ctx.getSelectedSimpleBatch=()=>({batchId:'BAT',exactItems:[]});
 ctx.window.buildSalesInvoicePayload=()=>({items:[{stockAllocations:[{source:'PURCHASED',qty:2}],qty:2}]});
 ctx.window.completeInvoice=()=>{called++};
 vm.runInNewContext(read(generator,'batch-invoice-source-select-v1.js'),ctx,{filename:'batch-invoice-source-select-v1.js'});
 assert.deepEqual(normal(ctx.window.buildSalesInvoicePayload()),{inventoryCostVersion:2,items:[{qty:2}]});
 ctx.window.completeInvoice(null);assert.equal(called,1);
 // Version unknown cannot post until it is resolved.
 version=0;await ctx.window.completeInvoice(null);assert.equal(called,2);
 console.log('PASS actual direct and batch quantity-only payload, combined selling-unit availability, version gate');
}
{
 const html=read(reversal,'index.html');
 const script=[...html.matchAll(/<script(?:\s[^>]*)?>([\s\S]*?)<\/script>/g)].map(x=>x[1]).find(s=>s.includes('function collectLines'));
 assert.ok(script);
 const els=new Map();let rows=[];
 const ctx={console,window:{BBInvoiceReversalAdapter:{}},document:{getElementById(id){if(!els.has(id))els.set(id,stub());return els.get(id)},addEventListener(){},querySelectorAll(){return []}}};
 const harness=script.replace(/\bstart\(\);\s*\}\)\(\);\s*$/,`
 window.__test={state,buildReturnSourceControls,buildSourceSummary,collectLines,syncRow,applyReturnType,updateRowValidation,sourceLabel};
 })();`);
 assert.notEqual(script,harness);
 vm.runInNewContext(harness,ctx,{filename:'reversal-page-script'});
 const t=ctx.window.__test;
 const group={lineId:'G',productName:'Milk group',entryType:'GROUP',saleMode:'BATCH',inventoryCostVersion:2,returnBasisReady:true,availableQty:4,unitPrice:5,returnProducts:[{productCode:'A',productName:'Milk A',qty:2},{productCode:'B',productName:'Milk B',qty:2}]};
 const exact={lineId:'E',productName:'Milk',entryType:'EXACT',saleMode:'DIRECT',inventoryCostVersion:2,returnBasisReady:true,availableQty:4,unitPrice:5,returnProducts:[{productCode:'A',qty:4}]};
 const legacy={...exact,inventoryCostVersion:1,sourceMode:'MIXED',originalPurchasedQty:2,originalZeroCostQty:2,remainingPurchasedQty:2,remainingZeroCostQty:2};
 assert.match(t.buildReturnSourceControls(group),/return-product-qty/);
 assert.doesNotMatch(t.buildReturnSourceControls(group),/Purchased|Zero-Cost/);
 assert.match(t.buildReturnSourceControls(exact),/Original sale cost restored/);
 assert.match(t.buildReturnSourceControls(legacy),/Purchased Return/);
 const input=(v,max,code)=>Object.assign(stub(),{value:String(v),max:String(max),dataset:{productCode:code}});
 const makeRow=(item,products)=>{
  const q=input(0,item.availableQty),m=stub(),amt=stub(),r=stub();
  const dest=(code)=>{const label=stub();return {dataset:{productCode:code},value:'WAREHOUSE',closest(){return label},label}};
  const destinations=products.map(p=>dest(p.dataset.productCode));
  r.dataset.lineId=item.lineId;r.querySelector=s=>({'.reverse-qty':q,'.line-message':m,'.line-amount':amt}[s]||null);
  r.querySelectorAll=s=>s==='.return-product-qty'?products:s==='.postclose-destination'?destinations:[];
  return {r,q,products,destinations};
 };
 const a=input(0,2,'A'),b=input(1,2,'B'),g=makeRow(group,[a,b]);
 rows=[g.r];els.get('productRows').querySelectorAll=()=>rows;els.get('returnType').value='Partial Reversal';t.state.lineMap.set('G',group);
 t.state.postcloseConfig={isPostClose:true,openBatches:[]};
 t.syncRow(g.r,true);assert.equal(g.q.value,'1');assert.equal(g.q.readOnly,true);
 assert.equal(g.destinations[0].label.style.display,'none');
 assert.deepEqual(normal(t.collectLines()),[{lineId:'G',qty:1,returnProducts:[{productCode:'B',qty:1}],destinations:[{productCode:'B',destinationType:'WAREHOUSE'}]}]);
 els.get('returnType').value='Full Reversal';t.applyReturnType();assert.equal(g.q.value,'4');assert.equal(b.value,'2');
 assert.equal(t.collectLines()[0].returnProducts.length,2);
 els.get('returnType').value='Partial Reversal';t.applyReturnType();a.value='0.1';b.value='0.2';t.syncRow(g.r,true);assert.equal(g.q.value,'0.3');
 b.value='3';t.syncRow(g.r,true);assert.throws(()=>t.collectLines(),/verify the reversal quantities/i);
 const e=makeRow(exact,[]);t.state.lineMap.clear();t.state.lineMap.set('E',exact);
 t.state.postcloseConfig=null;rows=[e.r];e.q.value='2';t.syncRow(e.r);
 assert.deepEqual(normal(t.collectLines()),[{lineId:'E',qty:2}]);
 assert.equal(t.sourceLabel([{productCode:'A',source:'PURCHASED',qty:1},{productCode:'A',source:'ZERO_COST',qty:1}]),'A 2');
 const service={...exact,lineId:'S',productName:'Synthetic service',stockTracked:false,returnProducts:[],availableQty:2};
 const sv=makeRow(service,[]);t.state.lineMap.clear();t.state.lineMap.set('S',service);rows=[sv.r];
 t.state.postcloseConfig={isPostClose:true,openBatches:[]};sv.q.value='1';t.syncRow(sv.r);
 assert.match(t.buildReturnSourceControls(service),/Financial reversal only/);
 assert.deepEqual(normal(t.collectLines()),[{lineId:'S',qty:1,destinations:[]}]);
 assert.equal(t.sourceLabel([],'S'),'No stock movement');
 console.log('PASS actual reversal functions: V1 fallback, exact/group and service return, routing, precision and over-return rejection');
}
for(const page of ['index.html','mobile.html'])assert.match(read(generator,page),/direct-sale-source-v1\.js\?v=inventory-v2-prep1/);
assert.match(read(reversal,'mobile.html'),/mobile-reversal\.js\?v=inventory-v2-prep1/);
assert.match(read(reversal,'mobile-reversal.js'),/mobileSkin=1&v=inventory-v2-prep1/);
console.log('PASS desktop/mobile entrypoint cache pins');
