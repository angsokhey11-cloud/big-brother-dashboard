// Exercise the actual candidate service worker in a network-free VM.
import assert from 'node:assert/strict';
import fs from 'node:fs';
import vm from 'node:vm';
const base=process.argv[2], version='20261228-inventory-v2-prep';
const source=fs.readFileSync(base+'/sw.js','utf8'), shell=fs.readFileSync(base+'/mobile.html','utf8');
const origin='https://pwa-test.invalid', scope=origin+'/big-brother-dashboard/';
const old='bb-mobile-shell-v214-cash-expense', next='bb-mobile-shell-v215-inventory-v2-prep';
let listeners={}, requested=[], skipped=false, claimed=false, failure=false;
const storage=new Map([[old,new Map()],['accounting-user-data',new Map()]]);
const toURL=r=>typeof r==='string'?r:r.url;
const caches={
  keys:async()=>[...storage.keys()],
  delete:async name=>storage.delete(name),
  open:async name=>{
    if(!storage.has(name))storage.set(name,new Map());
    const c=storage.get(name);
    return {
      add:async req=>{requested.push(req.url);if(failure&&req.url.includes('mobile-main-menu-v3.js'))throw Error('stale/missing candidate');c.set(req.url,new Response(req.url.includes('mobile.html')?shell:'synthetic resource'));},
      match:async req=>c.get(toURL(req))?.clone(),
      put:async(req,res)=>c.set(toURL(req),res.clone())
    };
  }
};
const self={registration:{scope},location:{origin},addEventListener:(n,cb)=>listeners[n]=cb,skipWaiting:async()=>{skipped=true;},clients:{claim:async()=>{claimed=true;}}};
vm.runInNewContext(source,{self,caches,Request,Response,URL,Promise,setTimeout,clearTimeout,fetch:async()=>{throw Error('offline (synthetic)');}});
const lifecycle=async type=>{let p;listeners[type]({waitUntil:v=>p=v});await p;};
failure=true;await assert.rejects(lifecycle('install'));assert.equal(skipped,false);assert(storage.has(old));
failure=false;await lifecycle('install');assert.equal(skipped,true);
for(const script of ['mobile.js','mobile-main-menu-v3.js','mobile-main-menu-stockcontrol-v5.js']){
  const url=scope+script+'?v='+version;
  assert(requested.includes(url),script);
  assert(storage.get(next).has(url),script);
}
assert(shell.includes('mobile.js?v='+version));
assert(shell.includes('mobile-main-menu-stockcontrol-v5.js?v='+version));
await lifecycle('activate');assert(claimed);assert(!storage.has(old));assert(storage.has('accounting-user-data'));
const respond=(url,method='GET')=>{let p;listeners.fetch({request:new Request(url,{method}),respondWith:r=>p=r,waitUntil:()=>{}});return p;};
const html=await (await respond(scope+'mobile.html')).text();
assert(html.includes('mobile.js?v='+version));
assert.equal(await respond('https://db-test.invalid/rest/v1/invoices'),undefined);
assert.equal(await respond(scope+'mobile.js','POST'),undefined);
assert.equal(await (await respond(scope+'mobile.js?v='+version)).text(),'synthetic resource');
console.log('PASS PWA cache install failure, new-version activation, offline shell, script cache and API/write bypass');
