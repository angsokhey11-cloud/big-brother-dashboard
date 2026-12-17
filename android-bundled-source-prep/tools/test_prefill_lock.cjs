const assert=require('node:assert/strict'),fs=require('node:fs'),path=require('node:path');
const read=p=>fs.readFileSync(path.join(process.argv[2],p),'utf8');
;(async()=>{
 for(const file of ['back-sale-mobile.html','mobile.html','batch-transfer.html']){
  const page=read('big-brother-stock-allocation/'+file);
  for(const m of page.matchAll(/<script(?:\s[^>]*)?>([\s\S]*?)<\/script>/gi))if(m[1].trim())new Function(m[1]);
  const start=page.indexOf('let bbPrefillSaving=false'),end=page.indexOf(file==='back-sale-mobile.html'?'async function saveShared':'async function save(){',start);
  assert(start>=0&&end>start);
  const nodes=new Proxy({}, {get:(o,k)=>o[k]||(o[k]={disabled:false,inert:false,textContent:'Save'})});
  const t=new Function('$','alert','confirm','editing',page.slice(start,end)+'return {run:bbRunPrefillSave,prepare:bbPreparePrefill,clear:bbClearUnconfirmed,pending:()=>bbPendingPrefill};')(id=>nodes[id],()=>{},()=>true,null);
  let release,requests=0;const gate=new Promise(r=>release=r);
  const work=async()=>{requests++;await gate;t.prepare({id:'TEST-1',created:'first',items:[{code:'test',qty:1}]});};
  const first=t.run(work);await t.run(work);assert.equal(requests,1);assert(nodes.save.disabled);release();await first;
  assert.equal(t.prepare({id:'TEST-2',created:'second',items:[{code:'test',qty:1}]}).id,'TEST-1');
  assert(!nodes.save.disabled);assert.throws(()=>t.prepare({id:'TEST-3',items:[{code:'test',qty:2}]}));assert(t.clear());assert.equal(t.pending(),null);
 }
 const loader=read('big-brother-stock-managemenet/back-sale-prefill-v1.js');
 new Function(loader);assert(loader.indexOf("await req('consume'")<loader.indexOf("setFlow('INFLOW')"));assert(loader.includes('if(importing||panel.dataset.loading)return'));assert(loader.includes("event.stopImmediatePropagation()"));
 
 console.log('PASS three prefill submit locks, stable retry identity and Back Sale claim-before-fill guard');
})().catch(e=>{console.error(e);process.exitCode=1});
