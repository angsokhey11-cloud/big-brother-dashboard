const assert=require('node:assert/strict'),http=require('node:http'),fs=require('node:fs'),os=require('node:os'),path=require('node:path');
const {chromium}=require('playwright');
const root=path.resolve(__dirname,'..'),out=process.env.PSC_TEST_OUTPUT||path.join(os.tmpdir(),'psc-history-test');fs.mkdirSync(out,{recursive:true});
const closed={id:'closed-14',report_no:14,location_code:'SR-01',opened_date:'2026-12-13',closed_date:'2027-01-01',closed_at:'2027-01-01T02:35:00Z',opening:{'AF-2L':118,'KIR0-830':0},closing:{'AF-2L':59}};
const active={id:'active-15',report_no:15,location_code:'SR-01',opened_date:'2027-01-01',closed_at:null,opening:{'AF-2L':59}};
const mk=(id,date,type,qty,code='AF-2L',extra={})=>({id,working_date:date,created_at:date+'T08:00:00Z',movement_type:type,reference:'INV:'+id.slice(1),customer_name:'=Untrusted customer',lines:[{product_code:code,qty}],...extra});
const records=[mk('M1','2026-12-13','in',5),mk('M2','2026-12-20','add',298),mk('M3','2027-01-01','out',362),mk('M4','2026-12-20','add',120,'KIR0-830'),mk('M5','2027-01-01','out',120,'KIR0-830'),mk('M6','2026-12-30','out',999,'AF-2L',{voided_at:'2026-12-31T05:00:00Z',void_reason:'Correction'})];
const summary=[{product_code:'AF-2L',opening:118,stock_in:5,additional:298,stock_out:362,closing:59},{product_code:'KIR0-830',opening:0,stock_in:0,additional:120,stock_out:120,closing:0}];
const v=(id,report,created,actual,current)=>({id,report_id:report.id,report_no:report.report_no,working_date:'2027-01-01',created_at:created,created_by:'account-id',staff_id:'SID-TEST',staff_name:'Test Staff',expected:{'AF-2L':59,'KIR0-830':0},counted:{'AF-2L':actual,'KIR0-830':0},explanation:actual===59?'':'=Missing stock',is_current:current});
const verifications=[v('v3',active,'2027-01-01T10:00:00Z',59,true),v('v2',closed,'2027-01-01T02:00:00Z',57,true),v('v1',closed,'2027-01-01T01:00:00Z',58,false)];
const server=http.createServer((req,res)=>{let f=path.join(root,new URL(req.url,'http://localhost').pathname);if(!f.startsWith(root+path.sep)||!fs.existsSync(f)||!fs.statSync(f).isFile()){res.writeHead(404);return res.end()}res.setHeader('Content-Type',f.endsWith('.js')?'text/javascript':f.endsWith('.css')?'text/css':'text/html');res.end(fs.readFileSync(f))});
(async()=>{
 await new Promise(r=>server.listen(0,'127.0.0.1',r));
 const b=await chromium.launch({headless:true});const errors=[],calls=[];
 try{
 for(const [name,viewport] of [['desktop',{width:1440,height:900}],['mobile',{width:390,height:844}]]){
  const page=await b.newPage({viewport,acceptDownloads:true});
  page.on('pageerror',e=>errors.push(e.message));
  await page.addInitScript(()=>{localStorage.setItem('BB_SUPABASE_DEV_SESSION_V1',JSON.stringify({access_token:'test-token',expires_at:Math.floor(Date.now()/1000)+100000,user:{id:'test'}}));window.print=()=>{window.__printed=true}});
  await page.route('**/bb-system-dialog-v1.js*',r=>r.fulfill({contentType:'text/javascript',body:'window.BBSystemDialog={confirm:async()=>false,alert:async()=>{},prompt:async()=>null}'}));
  await page.route('**/rest/v1/rpc/**',async route=>{const n=route.request().url().split('/').at(-1),a=route.request().postDataJSON();calls.push(n);let data;
   if(n==='bb_psc_bootstrap_v2')data={today:'2027-01-01',locations:[{code:'SR-01',name:'Siem Reap'},{code:'PP-01',name:'Phnom Penh'}],products:[{code:'AF-2L',name:'Ausfresh 2L',unit:'btl',active:true},{code:'KIR0-830',name:'Kirisu Milk 0% fat 830ml',unit:'btl',active:true}],canDeleteClosed:true,canCreate:true,canEdit:true,canClose:true};
   else if(n==='bb_psc_reports_v2')data=a.p_location==='SR-01'?[active,closed]:[];
   else if(n==='bb_psc_report_v2')data=a.p_report===closed.id?{report:closed,summary,records,counts:verifications.filter(x=>x.report_id===closed.id),daily:{summary,version:'test'},version:'test'}:{report:active,summary:[{product_code:'AF-2L',opening:59,stock_in:0,stock_out:0,additional:0,closing:59}],records:[],counts:[],daily:{summary:[],version:'test'},version:'test'};
   else if(n==='bb_psc_verification_history_v2'){const vs=a.p_location==='SR-01'?verifications.filter(x=>x.working_date>=a.p_from&&x.working_date<=a.p_to&&(!a.p_report||x.report_id===a.p_report)):[];data={total:vs.length,records:vs.slice(a.p_offset,a.p_offset+a.p_limit)}}
   else if(n==='bb_psc_recycle_v2')data=[];
   else throw Error('Unexpected RPC '+n);
   await route.fulfill({status:200,headers:{'access-control-allow-origin':'*','content-type':'application/json'},body:JSON.stringify(data)});
  });
  await page.route('**/auth/v1/**',r=>r.abort());
  await page.goto('http://127.0.0.1:'+server.address().port+'/physical-stock-control.html');
  await page.locator('[data-open="history"]').click();
  await page.locator('[data-report="closed-14"]').click();
  await page.locator('.history-report-table').waitFor();
  assert.match(await page.locator('.history-report-table tbody tr').first().innerText(),/Ausfresh 2L\s+btl\s+118\s+5\s+298\s+362\s+59/);
  assert.equal(await page.locator('.history-report-table tbody tr').count(),2);
  assert.match(await page.locator('#period-selection').innerText(),/5 matching/);
  assert.equal(await page.locator('[data-edit],[data-void]').count(),0);
  if(name==='desktop'){
   const [download]=await Promise.all([page.waitForEvent('download'),page.locator('#report-excel').click()]);await download.saveAs(path.join(out,'closed.xlsx'));
   await page.locator('#period-from').evaluate(e=>{e.value='2027-01-01';e.dispatchEvent(new Event('change',{bubbles:true}))});
   assert.match(await page.locator('#period-selection').innerText(),/2 matching/);
   assert.match(await page.locator('.history-report-table tbody tr').first().innerText(),/118\s+5\s+298\s+362\s+59/);
   await page.locator('#period-reset').click();assert.match(await page.locator('#period-selection').innerText(),/5 matching/);
  }
  await page.locator('#daily-mode').click();await page.locator('#preview-date').waitFor({state:'attached'});assert.equal(await page.locator('#preview-date').inputValue(),'2027-01-01');
  await page.locator('#period-mode').click();await page.locator('.history-report-table').waitFor();
  await page.locator('#report-print').click();assert.equal(await page.evaluate(()=>window.__printed),true);
  await page.locator('#return-history').click();await page.locator('#history-verifications').click();
  await page.locator('[data-verification="v2"]').waitFor();assert.equal(await page.locator('[data-verification]').count(),3);
  assert.match(await page.locator('.verification-row').last().innerText(),/Earlier ledger/);
  await page.locator('[data-verification="v2"]').click();await page.locator('.verification-table').waitFor();assert.match(await page.locator('.verification-table tbody tr').first().innerText(),/59\s+57\s+-2/);
  assert.match(await page.locator('.report-meta').innerText(),/Test Staff/);assert.match(await page.locator('.verification-note').innerText(),/=Missing stock/);
  if(name==='desktop'){const [dl]=await Promise.all([page.waitForEvent('download'),page.locator('#verification-excel').click()]);await dl.saveAs(path.join(out,'verification.xlsx'))}
  await page.locator('#verification-back').click();await page.locator('#verify-report').selectOption(closed.id);await page.locator('#verify-search').click();await page.locator('[data-verification="v2"]').waitFor();assert.equal(await page.locator('[data-verification]').count(),2);
  await page.locator('#refresh').click();await page.waitForFunction(()=>!document.getElementById('context').inert&&!document.getElementById('view').inert);await page.locator('[data-verification="v2"]').waitFor();assert.equal(await page.locator('[data-verification]').count(),2);
  await page.waitForFunction(()=>!document.getElementById('context').inert&&!document.getElementById('view').inert);await page.locator('#warehouse').selectOption('PP-01');await page.locator('[data-open="history"]').click();await page.locator('#history-verifications').click();await page.getByText('No daily stock verifications in this period.').waitFor();assert.equal(await page.locator('[data-verification]').count(),0);
  assert.equal(await page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth+1),true);
  console.log('PASS '+name+' full-period snapshot, daily view, read-only transactions, verification history with repeat records, filters, refresh and location isolation');
  await page.close();
 }
 assert.deepEqual(errors,[]);assert(calls.every(n=>/^bb_psc_(bootstrap|reports|report|verification_history|recycle)_v2$/.test(n)));console.log('PASS no write RPCs',out);
 }finally{await b.close();server.close()}
})().catch(e=>{console.error(e);server.close();process.exitCode=1});
