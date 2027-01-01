const assert=require('node:assert/strict'),http=require('node:http'),fs=require('node:fs'),path=require('node:path');
const {chromium}=require('playwright');
const root=path.resolve(process.env.STOCK_ROOT||'.');
const products=[
 {productCode:'MIX',productName:'Kirisu Milk 3% fat 2L',unit:'btl',warehouseQty:30,batchQty:486,goodQty:516,damagedQty:2,averageCost:3.7,goodValue:1909.2,damageValue:7.4,expiryLots:[{scope:'W',expiryDate:'2027-01-21',qty:30},{scope:'B',expiryDate:'2027-01-16',qty:486},{scope:'D',expiryDate:'2027-01-20',qty:2}]},
 {productCode:'WH',productName:'Warehouse only',warehouseQty:10,batchQty:0,goodQty:10,damagedQty:0,averageCost:2,goodValue:20,expiryLots:[{scope:'W',expiryDate:'2027-01-21',qty:10}]},
 {productCode:'B',productName:'Batch only',warehouseQty:0,batchQty:20,goodQty:20,damagedQty:0,averageCost:2,goodValue:40,expiryLots:[{scope:'B',expiryDate:'2027-01-21',qty:20}]},
 {productCode:'ZERO',productName:'No stock',warehouseQty:0,batchQty:0,goodQty:0,damagedQty:0,expiryLots:[]}];
const report={success:true,version:'V2',inventoryCostVersion:2,canViewBeginningStock:true,totals:{warehouseQty:40,batchQty:506,goodQty:546,damageQty:2,warehouseValue:150,batchValue:1800,goodValue:1950,damageValue:7.4},products};
const server=http.createServer((req,res)=>{const f=path.join(root,new URL(req.url,'http://localhost').pathname);if(!f.startsWith(root+path.sep)||!fs.existsSync(f)||!fs.statSync(f).isFile()){res.writeHead(404);return res.end()}res.setHeader('Content-Type',f.endsWith('.js')?'text/javascript':f.endsWith('.css')?'text/css':'text/html');res.end(fs.readFileSync(f))});
(async()=>{await new Promise(r=>server.listen(0,'127.0.0.1',r));const browser=await chromium.launch({headless:true});try{
 for(const [entry,width] of [['index.html',1440],['mobile.html',390]]){
  const page=await browser.newPage({viewport:{width,height:844},isMobile:width<700,hasTouch:width<700});const errors=[];page.on('pageerror',e=>errors.push(e.message));
  await page.addInitScript(()=>localStorage.setItem('BB_SUPABASE_DEV_SESSION_V1',JSON.stringify({access_token:'fixture-token',expires_at:9999999999,user:{id:'fixture'}})));
  await page.route('**/company-product-order.js*',r=>r.fulfill({contentType:'text/javascript',body:'window.BBProductOrder={ready:async()=>{},map:new Map()};'}));
  await page.route('**/rest/v1/rpc/**',r=>{const headers={'access-control-allow-origin':'*','access-control-allow-methods':'POST, OPTIONS','access-control-allow-headers':'apikey, authorization, content-type'};if(r.request().method()==='OPTIONS')return r.fulfill({status:204,headers});assert.equal(r.request().url().split('/').pop(),'bb_stock_report_fast');return r.fulfill({headers,json:report})});
  await page.goto('http://127.0.0.1:'+server.address().port+'/'+entry+'?embed=1');await page.locator('[data-code=MIX]').waitFor();assert.equal(await page.locator('.chip.active').getAttribute('data-filter'),'warehouse');
  const codes=()=>page.locator('.v2-stock-item').evaluateAll(e=>e.map(x=>x.dataset.code).sort());assert.deepEqual(await codes(),['MIX','WH']);assert.equal(await page.locator('[data-label=Batch]').count(),0);
  const mixed=page.locator('[data-code=MIX]');await mixed.locator('summary').click();
  const lots=()=>mixed.locator('tbody tr td:first-child').allTextContents();
  assert.deepEqual(await lots(),['Warehouse','Damaged']);assert.equal(await mixed.locator('[data-label=Warehouse]').textContent(),'30');assert.equal(await mixed.locator('[data-label="Inventory value"]').textContent(),'$1,916.60');
  await page.locator('[data-filter=all]').click();assert.deepEqual(await codes(),['B','MIX','WH','ZERO']);assert.equal(await mixed.locator('[data-label=Batch]').textContent(),'486');assert.deepEqual(await lots(),['Warehouse','Open batch','Damaged']);
  await page.locator('[data-filter=batch]').click();assert.deepEqual(await codes(),['B','MIX']);await page.locator('[data-filter=warehouse]').click();assert.deepEqual(await lots(),['Warehouse','Damaged']);
  await page.locator('#refreshBtn').click();await page.waitForFunction(()=>document.querySelector('#status')?.textContent.includes('Live Stock loaded'));assert.equal(await page.locator('.chip.active').getAttribute('data-filter'),'warehouse');assert.deepEqual(await lots(),['Warehouse','Damaged']);
  await page.reload();await page.locator('[data-code=MIX]').waitFor();assert.equal(await page.locator('.chip.active').getAttribute('data-filter'),'warehouse');assert.deepEqual(await codes(),['MIX','WH']);assert.deepEqual(errors,[]);
  await page.close();console.log('PASS actual '+entry+' '+width+' warehouse startup, expiry scope, mixed stock, other filters, refresh and reload');
 }
}finally{await browser.close();server.close()}})().catch(e=>{console.error(e);server.close();process.exitCode=1});