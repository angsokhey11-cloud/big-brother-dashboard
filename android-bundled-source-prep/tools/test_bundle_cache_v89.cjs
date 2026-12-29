const assert=require('node:assert/strict'), fs=require('node:fs'), path=require('node:path'),vm=require('node:vm');
const root=process.argv[2], old=process.argv[3];
const origin='https://app.bigbrother.test';
async function check(sub,oldName){
 const dir=path.join(root,'big-brother-dashboard',sub), oldDir=path.join(old,'big-brother-dashboard',sub);
 const scope=origin+'/big-brother-dashboard/'+sub, key=p=>new URL(p,scope).href;
 const read=p=>fs.readFileSync(path.join(dir,p),'utf8');
 const newName=read('sw.js').match(/const CACHE='([^']+)'/)[1];
 const ver=read('mobile.html').match(/mobile-main-menu-stockcontrol-v5\.js\?v=([^"]+)/)[1];
 assert(newName!==oldName && /^bbui-[a-f0-9]{16}$/.test(ver));
 const events={}, stores=new Map(); let offline=false, claimed=false;
 const copy=r=>r?.clone();
 const fetchAsset=async request=>{
  if(offline)throw Error('simulated offline');
  const u=new URL(typeof request==='string'?request:request.url);
  const p=path.join(root,decodeURIComponent(u.pathname));
  if(!fs.existsSync(p)||!fs.statSync(p).isFile())throw Error('missing bundled asset '+u.pathname);
  return new Response(fs.readFileSync(p));
 };
 const caches={
  async open(n){
   if(!stores.has(n))stores.set(n,new Map());
   const m=stores.get(n);
   return {async add(r){const v=await fetchAsset(r);m.set(r.url,v);},
    async put(r,v){m.set(typeof r==='string'?r:r.url,v);},
    async match(r,opt={}){const k=typeof r==='string'?r:r.url;if(m.has(k))return copy(m.get(k));if(opt.ignoreSearch)for(const [s,v] of m)if(s.split('?')[0]===k.split('?')[0])return copy(v)}};
  },async keys(){return [...stores.keys()]},async delete(n){return stores.delete(n)}
 };
 // Seed exact prior installed V88 cached HTML and menu script.
 const stale=await caches.open(oldName);
 const oldHtml=fs.readFileSync(path.join(oldDir,'mobile.html'),'utf8');
 const oldSrc=oldHtml.match(/src="(mobile-main-menu-stockcontrol-v5\.js\?v=[^"]+)"/)[1];
 await stale.put(key('mobile.html'),new Response(oldHtml));
 await stale.put(key(oldSrc),new Response(fs.readFileSync(path.join(oldDir,'mobile-main-menu-stockcontrol-v5.js'))));
 assert.match(await (await stale.match(key(oldSrc))).text(),/Outstanding Stock Loan/);
 await caches.open('bb-business-snapshot-test');await caches.open('other-cache-test');
 const self={registration:{scope},location:{origin},clients:{claim:async()=>{claimed=true}},skipWaiting:async()=>{},addEventListener:(n,f)=>events[n]=f};
 vm.runInNewContext(read('sw.js'),{self,caches,URL,Request,Response,fetch:fetchAsset,Promise,console});
 for(const n of ['install','activate']){let done;events[n]({waitUntil:p=>done=p});await done;}
 assert(claimed);assert(stores.has(newName));assert(!stores.has(oldName));
 assert(stores.has('bb-business-snapshot-test')&&stores.has('other-cache-test'));
 offline=true;
 async function request(p){let resp,pending;events.fetch({request:new Request(key(p)),waitUntil:x=>pending=x,respondWith:x=>resp=x});assert(resp);const s=await(await resp).text();if(pending)await pending;return s;}
 const html=await request('mobile.html');
 for(const f of ['mobile.js','mobile-main-menu-stockcontrol-v5.js','mobile-sales-support-home.js','pwa-install.js']){
  const match=html.match(new RegExp(f.replaceAll('.','\\.')+'\\?v=([^"\\s]+)'));
  assert(match,f+' unavailable in HTML');
  if(f==='mobile.js'||f==='mobile-main-menu-stockcontrol-v5.js')assert.equal(match[1],ver);
  const code=await request(f+'?v='+match[1]);assert.equal(code,read(f));
 }
 const invdir=path.join(root,'big-brother-invoice-generator');
 const adapter=fs.readFileSync(path.join(invdir,'supabase-adapter.js'),'utf8');
 assert(!adapter.includes('bbCustomerSearchTimer') && adapter.includes('bb_sales_search_other_location_customers_v2'));
 assert(adapter.includes('bbCustomerListForLocation'));
 const route=read('mobile-main-menu-stockcontrol-v5.js').match(/big-brother-invoice-generator\/mobile\.html\?embed=1&v=([^'"]+)/)[1];
 assert(/^bbui-[a-f0-9]{16}$/.test(route));
 for(const f of ['mobile.html','index.html']){
   const h=fs.readFileSync(path.join(invdir,f),'utf8');
   assert(h.includes('supabase-adapter.js?v='+route) && h.includes('desktop-source-v20260924-invoiceseq1.html?v='+route));
 }
 const script=await request('mobile-main-menu-stockcontrol-v5.js?v='+ver);
 assert(!script.includes('Pending Borrowed Stock'));
 let menu='';
 const buttons=[{dataset:{menuRoute:'stock-report'}},{dataset:{menuRoute:'stock-pending-borrow'}}];
 const host={classList:{add(){}},querySelectorAll:s=>s.includes('data-menu-route')?buttons:[],set innerHTML(s){menu=s}};
 const doc={readyState:'loading',addEventListener(){},getElementById:id=>id==='menuGrid'?host:id==='menuScreen'?{hidden:false}:null};
 const window={};vm.runInNewContext(script,{document:doc,window,URL,console});
 window.BBMobileRouteV4.rebuildMenu();
 assert.match(menu,/data-bb-route="stock-pending-borrow"[\s\S]*?<strong>Outstanding Stock Loan<\/strong>/);
 assert(!menu.includes('Pending Borrowed Stock'));
 buttons.pop();window.BBMobileRouteV4.rebuildMenu();assert(!menu.includes('stock-pending-borrow'),'Unauthorized route appeared');
 console.log('PASS',sub||'main','cached V88 shell -> content-fingerprinted V89, exact invoice loader versions and permissions');
}
(async()=>{await check('','bb-mobile-shell-v88-loan');await check('offline-test/','bb-mobile-preview-shell-v88-loan')})().catch(e=>{console.error(e);process.exit(1)});
