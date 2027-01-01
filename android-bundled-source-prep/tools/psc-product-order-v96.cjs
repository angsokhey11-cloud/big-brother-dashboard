const assert=require('node:assert/strict'),http=require('node:http'),fs=require('node:fs'),path=require('node:path');
const {chromium}=require('playwright');
const root=path.resolve(__dirname,'..'),orderScript=fs.readFileSync(path.join(root,'.psc-order-source','company-product-order.js'),'utf8');
const today=new Intl.DateTimeFormat('en-CA',{timeZone:'Asia/Phnom_Penh',year:'numeric',month:'2-digit',day:'2-digit'}).format(new Date());
const products=[{code:'P1',name:'Milk',unit:'btl',active:true,packQty:5},{code:'P2',name:'Yogurt',unit:'cup',active:true},{code:'P3',name:'Juice',unit:'btl',active:true},{code:'P4',name:'Historic',unit:'btl',active:false},{code:'P5',name:'Unranked',unit:'btl',active:true}];
const report={id:'r1',report_no:1,opened_date:today,opening:{P1:5,P2:2,P4:-1}};
const summary=[{product_code:'P1',opening:5,closing:5},{product_code:'P2',opening:2,closing:2},{product_code:'P3',opening:0,closing:0},{product_code:'P4',opening:-1,closing:-1}];
const server=http.createServer((req,res)=>{const f=path.join(root,new URL(req.url,'http://localhost').pathname);if(!f.startsWith(root+path.sep)||!fs.existsSync(f)||!fs.statSync(f).isFile()){res.writeHead(404);return res.end()}res.setHeader('Content-Type',f.endsWith('.js')?'text/javascript':f.endsWith('.css')?'text/css':'text/html');res.end(fs.readFileSync(f))});
(async()=>{
await new Promise(resolve=>server.listen(0,'127.0.0.1',resolve));
const browser=await chromium.launch({headless:true});
try{
 for(const width of [1440,390]){
 const page=await browser.newPage({viewport:{width,height:900}});let order=['P3','P2','P1','P4'],revision=1,orderCalls=0,failOrder=false,unexpected=[];
 await page.addInitScript(()=>localStorage.setItem('BB_SUPABASE_DEV_SESSION_V1',JSON.stringify({access_token:'test-token',expires_at:9999999999,user:{id:'order-test'}})));
 await page.route('**/company-product-order.js*',r=>r.fulfill({contentType:'text/javascript',body:orderScript}));
 await page.route('**/bb-system-dialog-v1.js*',r=>r.fulfill({contentType:'text/javascript',body:'window.BBSystemDialog={confirm:async()=>true,alert:async()=>{},prompt:async()=>null}'}));
 await page.route('**/rest/v1/rpc/**',async r=>{
  const headers={'access-control-allow-origin':'*','access-control-allow-methods':'POST, OPTIONS','access-control-allow-headers':'apikey, authorization, content-type'};
  if(r.request().method()==='OPTIONS')return r.fulfill({status:204,headers});
  const n=r.request().url().split('/').pop(),a=r.request().postDataJSON();let data;
  if(n==='bb_company_product_order'){orderCalls++;if(failOrder)return r.fulfill({status:503,headers,json:{message:'Unavailable'}});data={revision:String(revision),groups:[],products:order.map((code,i)=>({code,sortOrder:i+1}))}}
  else if(n==='bb_psc_bootstrap_v2')data={today,locations:[{code:'SR',name:'Siem Reap'},{code:'PP',name:'Phnom Penh'}],products,canCreate:true,canClose:true,canEdit:true,userId:'order-test'};
  else if(n==='bb_psc_reports_v2')data=a.p_location==='SR'?[report]:[];
  else if(n==='bb_psc_report_v2')data={report,summary,records:[],counts:[],daily:{summary,version:'v1'}};
  else if(n==='bb_psc_opening_products_v2')data=['P1','P3','P4'];
  else if(n==='bb_psc_customers_v2')data=[];
  else {unexpected.push(n);return r.fulfill({status:400,headers,json:{message:'Unexpected RPC '+n}})}
  await r.fulfill({status:200,headers,json:data});
 });
 await page.goto('http://127.0.0.1:'+server.address().port+'/physical-stock-control.html');
 await page.locator('.balance-item').first().waitFor();
 const names=sel=>page.locator(sel).allTextContents();
 const buttonCodes=()=>page.locator('#choices [data-product]').evaluateAll(els=>els.map(e=>e.dataset.product));
 const countCodes=()=>page.locator('.count-table tbody tr').evaluateAll(els=>els.map(e=>e.querySelector('[data-count]').dataset.count));
 const go=async screen=>{await page.locator('[data-open="'+screen+'"]').click();await page.waitForFunction(()=>!document.getElementById('view').inert)};
 const home=async()=>{await page.locator('#home').click();await page.locator('[data-open="in"]').waitFor();await page.waitForFunction(()=>!document.getElementById('view').inert)};
 const openPicker=async()=>{await page.locator('#add-product').click();await page.locator('#picker[open]').waitFor()};
 const closePicker=async()=>{await page.locator('#close-picker').click();await page.locator('#picker').waitFor({state:'hidden'})};
 assert.deepEqual(await names('.balance-item strong'),['Yogurt','Milk','Historic']);
 assert.deepEqual((await names('.overview-report-summary thead th')).slice(1),['Yogurt','Milk','Historic']);
 await go('in');await openPicker();assert.deepEqual(await buttonCodes(),['P3','P2','P1','P5']);
 await page.locator('#search-product').fill('milk');assert.deepEqual(await buttonCodes(),['P1']);await closePicker();await home();
 await go('add');await openPicker();assert.deepEqual(await buttonCodes(),['P3','P2','P1','P5']);await closePicker();await home();
 await go('out');await openPicker();assert.deepEqual(await buttonCodes(),['P2','P1']);await closePicker();await home();
 await go('count');assert.deepEqual(await countCodes(),['P2','P1','P4']);await page.locator('#extra').click();await page.locator('#picker[open]').waitFor();assert.deepEqual(await buttonCodes(),['P3','P5']);await closePicker();await home();
 await go('preview');assert.deepEqual((await names('#product-filter option')).slice(1),['Yogurt','Milk','Historic']);await home();
 assert.equal(orderCalls,1,'shared order cached for all screens');
 order=['P1','P2','P3','P4'];revision++;await page.locator('#refresh').click();await page.waitForFunction(()=>!document.getElementById('view').inert&&document.querySelector('.balance-item strong')?.textContent==='Milk');
 assert.deepEqual(await names('.balance-item strong'),['Milk','Yogurt','Historic']);assert.equal(orderCalls,2);
 failOrder=true;await page.locator('#refresh').click();await page.waitForFunction(()=>!document.getElementById('view').inert);assert.deepEqual(await names('.balance-item strong'),['Milk','Yogurt','Historic']);assert.equal(orderCalls,3);
 await page.locator('#warehouse').selectOption('PP');await page.waitForFunction(()=>!document.getElementById('view').inert&&document.querySelector('[data-open="opening"]')?.disabled===false);
 await go('opening');await openPicker();assert.deepEqual(await buttonCodes(),['P1','P3']);await closePicker();
 assert.deepEqual(unexpected,[]);await page.close();console.log('PASS',width,'actual shared arrangement, refresh/cache, eligibility, verification, history filter and opening picker');
 }
}finally{await browser.close();server.close()}
})().catch(e=>{console.error(e);server.close();process.exitCode=1});