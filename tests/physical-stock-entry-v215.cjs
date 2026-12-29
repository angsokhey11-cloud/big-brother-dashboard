const {chromium}=require('playwright'),assert=require('node:assert/strict'),http=require('node:http'),fs=require('node:fs'),path=require('node:path');
const base=path.join(__dirname,'..');
(async()=>{
const server=http.createServer((req,res)=>{let u=new URL(req.url,'http://localhost');let f=path.join(base,u.pathname);if(!f.startsWith(base)||!fs.existsSync(f)||!fs.statSync(f).isFile()){res.writeHead(404);return res.end()}res.setHeader('Content-Type',f.endsWith('.js')?'text/javascript':f.endsWith('.css')?'text/css':'text/html');res.end(fs.readFileSync(f))}).listen(0,'127.0.0.1');
const browser=await chromium.launch({headless:true,...(process.env.CHROMIUM_PATH?{executablePath:process.env.CHROMIUM_PATH}:{})});
try{
const page=await browser.newPage({viewport:{width:390,height:844},isMobile:true,hasTouch:true}),date='2026-12-29',id='report-1',user='me';const products=[{code:'P1',name:'Milk',unit:'btl',active:true,packQty:5,packName:'Pack'},{code:'P2',name:'Yogurt',unit:'cup',active:true},{code:'P3',name:'Extra',unit:'btl',active:true},{code:'P4',name:'Exhausted',unit:'btl',active:true},{code:'P5',name:'Negative Balance',unit:'btl',active:true}];const report={id,report_no:1,opened_date:'2026-12-27',opening:{P1:5,P2:2,P3:0,P4:0,P5:-1}};let records=[],calls=[],fail=false,expected=[{product_code:'P1',opening:5,closing:5},{product_code:'P2',opening:2,closing:2},{product_code:'P3',opening:0,closing:0},{product_code:'P4',opening:1,closing:0},{product_code:'P5',opening:0,closing:-1}];
await page.addInitScript(()=>localStorage.setItem('BB_SUPABASE_DEV_SESSION_V1',JSON.stringify({access_token:'fake-token',user:{id:'me'},expires_at:9999999999})));
await page.route('**/rest/v1/rpc/**',async route=>{
 if(route.request().method()==='OPTIONS')return route.fulfill({status:204,headers:{'access-control-allow-origin':'*','access-control-allow-methods':'POST, OPTIONS','access-control-allow-headers':'apikey, authorization, content-type'}});
 const n=route.request().url().split('/').pop(),p=route.request().postDataJSON();let data;
 if(n==='bb_psc_bootstrap_v2')data={locations:[{code:'SR',name:'Siem Reap'}],products,userId:user,canCreate:true,canEdit:true,canClose:true,today:date};
 else if(n==='bb_psc_reports_v2')data=[report];
 else if(n==='bb_psc_report_v2')data={report,records,summary:expected,daily:{summary:expected,version:'v1'},counts:[]};
 else if(n==='bb_psc_customers_v2'){assert.equal(p.p_location,'SR');data=['បង ណាក់','Known Customer']}
 else if(n==='bb_psc_save_entry_v2'){calls.push(p);if(fail)return route.fulfill({status:400,headers:{'access-control-allow-origin':'*'},json:{message:'Simulated failure'}});records.push({id:p.p_id,report_id:id,working_date:date,created_at:new Date(Date.now()+records.length*1000).toISOString(),created_by:user,movement_type:p.p_type,reference:p.p_reference,customer_name:p.p_customer,lines:p.p_lines});data=p.p_id}
 else if(n==='bb_psc_count_v2'){calls.push(p);data=p.p_id}
 else throw Error(n);
 await route.fulfill({headers:{'access-control-allow-origin':'*'},json:data});
});
await page.goto('http://127.0.0.1:'+server.address().port+'/physical-stock-control.html');
await page.addStyleTag({content:'input[type=date]{position:static!important;opacity:1!important}input[type=hidden]{display:block!important}'});
await page.getByRole('button',{name:/Stock In/}).click();await page.locator('#invoice-number').waitFor();assert.equal(await page.locator('#date').inputValue(),date);assert.equal(await page.locator('.date-value').first().textContent(),'29-Dec-2026');
assert.equal(await page.locator('input[type=date]').count(),0);assert.equal(await page.locator('#date').isVisible(),false);
await page.locator('#context .date-trigger').click();await page.locator('.psc-calendar[open]').waitFor();
assert.equal(await page.locator('[data-cal-date="2026-12-30"]').isDisabled(),true);
assert.equal(await page.locator('[data-cal-date="2026-12-26"]').isDisabled(),true);
await page.locator('[data-cal-date="2026-12-28"]').click();assert.equal(await page.locator('#date').inputValue(),'2026-12-28');assert.equal(await page.locator('#context .date-value').textContent(),'28-Dec-2026');
await page.locator('#context .date-trigger').click();await page.locator('[data-cal-today]').click();assert.equal(await page.locator('#date').inputValue(),date);

await page.locator('#customer-name').fill('បងណាក់');await page.getByRole('button',{name:'បង ណាក់'}).click();assert.equal(await page.locator('#customer-name').inputValue(),'បង ណាក់');
await page.locator('#save').click();await page.locator('#bbSystemDialogRoot').waitFor();await page.locator('#bbSystemDialogRoot .bb-dialog-btn-primary').click();
const add=async()=>{await page.locator('#add-product').click();await page.getByRole('button',{name:/Milk/}).click();await page.locator('[data-qty]').fill('1')};
await page.locator('#invoice-number').fill('100');await add();await page.locator('#save').click();await page.waitForFunction(()=>document.querySelector('#invoice-number')?.value===''&&document.querySelector('.recent-movements')?.textContent.includes('INV:100'));
assert.equal(calls[0].p_customer,'បង ណាក់');assert.equal(calls[0].p_reference,'INV:100');
for(let i=101;i<=103;i++){await page.locator('#invoice-number').fill(String(i));await page.locator('#customer-name').fill('New Customer');await add();await page.locator('#save').click();await page.waitForFunction(i=>document.querySelector('#invoice-number')?.value===''&&document.querySelector('.recent-movements')?.textContent.includes('INV:'+i),i)}
assert.equal(await page.locator('.recent-movements article').count(),3);assert.ok(!(await page.locator('.recent-movements').textContent()).includes('INV:100'));
await page.locator('#invoice-number').fill('104');await page.locator('#customer-name').fill('Unsaved');await add();fail=true;await page.locator('#save').click();await page.getByText('Simulated failure').waitFor();assert.equal(await page.locator('#invoice-number').inputValue(),'104');assert.equal(await page.locator('#customer-name').inputValue(),'Unsaved');fail=false;await page.locator('#save').click();await page.waitForFunction(()=>document.querySelector('#invoice-number')?.value==='');assert.equal(calls.at(-1).p_id,calls.at(-2).p_id);
await page.locator('#view-preview').click();await page.getByText('Recorded Transactions').waitFor();assert.equal(await page.locator('#preview-date').inputValue(),date);assert.equal(await page.locator('.preview-date-row .date-value').textContent(),'29-Dec-2026');
await page.locator('.preview-date-row .date-trigger').click();await page.locator('[data-cal-date="2026-12-28"]').click();assert.equal(await page.locator('.preview-date-row .date-value').textContent(),'28-Dec-2026');
await page.locator('#preview-latest').click();assert.equal(await page.locator('.preview-date-row .date-value').textContent(),'29-Dec-2026');
await page.locator('#ref-search').fill('New Customer');assert.ok((await page.locator('#record-list').textContent()).includes('INV:103'));
await page.locator('#home').click();await page.getByRole('button',{name:/Daily Stock Verification/}).click();await page.locator('.count-table').waitFor();assert.equal(await page.locator('.count-table tbody tr').count(),3);assert.equal(await page.locator('[data-count=P3]').count(),0);assert.equal(await page.locator('[data-count=P4]').count(),0);assert.equal(await page.locator('[data-count=P5]').count(),1);assert.equal(await page.locator('[data-count=P1][data-part=packs]').count(),1);assert.equal(await page.locator('[data-count=P2][data-part=packs]').count(),0);
await page.locator('[data-count=P1][data-part=packs]').fill('2');await page.locator('[data-count=P1][data-part=loose]').fill('3');assert.equal(await page.locator('[data-total=P1]').textContent(),'13');await page.locator('#verify').click();await page.getByText('Enter actual count for every product, including zero.').waitFor();await page.locator('[data-count=P2][data-part=loose]').fill('0');await page.locator('[data-count=P5][data-part=loose]').fill('0');await page.locator('#extra').click();await page.locator('[data-product=P3]').click();await page.locator('[data-count=P3][data-part=loose]').fill('3');await page.locator('#verify').click();await page.locator('#count-note').fill('Counted surplus');await page.locator('#submit-count').click();await page.getByRole('button',{name:/Stock In/}).waitFor();assert.deepEqual(calls.at(-1).p_counts,{P1:13,P2:0,P3:3,P4:0,P5:0});
await page.getByRole('button',{name:/Additional Stock/}).click();await page.locator('#invoice-number').waitFor();assert.equal(await page.locator('#customer-name').count(),0);
await page.locator('#home').click();await page.getByRole('button',{name:/Stock Out/}).click();await page.locator('#customer-name').waitFor();await page.locator('#invoice-number').fill('101');await add();await page.locator('#save').click();await page.waitForFunction(()=>document.querySelector('.recent-movements')?.textContent.includes('INV:101'));assert.equal(calls.at(-1).p_type,'out');
console.log('PASS mobile calendar and date bounds, zero balance filtering, unexpected stock, negative reconciliation, entry and retry protections');
}finally{await browser.close();server.close()}
})().catch(e=>{console.error(e);process.exit(1)});
