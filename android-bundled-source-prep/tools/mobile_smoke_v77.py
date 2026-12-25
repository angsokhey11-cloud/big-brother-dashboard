from pathlib import Path as P
import re,shutil
from playwright.sync_api import sync_playwright
import tempfile,os,threading,zipfile,http.server
apk=zipfile.ZipFile(next(P('release-files').glob('*.apk')))
os.chdir(tempfile.mkdtemp())
for n,name in [('21','expenses'),('13','daily-cash-collection'),('15','admin-work')]:
 P(n).mkdir()
 for key in apk.namelist():
  prefix='assets/big-brother-'+name+'/'
  if key.startswith(prefix) and '/' not in key[len(prefix):] and not key.endswith('/'):
   (P(n)/P(key).name).write_bytes(apk.read(key))
out=P('www')
out.mkdir()
for f in ['21/mobile.html','21/mobile-expense.css','21/mobile-expense.js','21/index.html','21/legacy-google-v1.7.html','13/closing-receipts-v1.js']:
 shutil.copy(f,out)
(out/'supabase-expenses-adapter.js').write_text("""window.BBExpensesAdapter={jsonp:async()=>({success:true,categories:[],paymentMethods:['Cash'],expenses:[],payees:[]}),rpc:async()=>[{salesmanName:'Example',locationCode:'A'}]}""")
p=out/'index.html'
p.write_text(p.read_text().replace('https://app.bigbrother.test/big-brother-dashboard/bb-system-dialog-v1.js','blank.js'))
(out/'blank.js').write_text('')
s=P('15/user-permissions.html').read_text().replace('https://app.bigbrother.test/big-brother-dashboard/bb-system-dialog-v1.js','blank.js')
s=s[:s.index('(async()=>{try{await ensure();')]+"""const u={email:'test-account-name@example.com',userId:'abc',role:'viewer',approved:true,active:true};profile={modules:[]};data={users:[u],modules:[{group:'Accounting',name:'Daily Cash Collection',moduleKey:'cash',allowCreate:true}],locations:[{locationCode:'PP',locationName:'Phnom Penh'}]};rpc=async()=>({user:u,modules:[]});renderUsers();renderSummary();loading(false)</script></body></html>"""
(out/'user.html').write_text(s)
(out/'receipt.html').write_text("""<!doctype html><meta charset=utf-8><button id=dailyCashSummaryBtn>Summary</button><script>localStorage.BB_SUPABASE_DEV_SESSION_V1=JSON.stringify({user:{id:'sample'}});window.BBDailyCashAdapter={ensureSession:async()=>({user:{id:'sample'},access_token:'mock'}),rpc:async n=>n.includes('receipts')?{success:true,receipts:[{receiptId:'DCC-1',location:'សៀមរាប',cashCounted:true,totalUSD:100,totalKHR:1250000,salesLines:Array.from({length:3},(_,i)=>({customer:'បង ណាក់',invoiceNo:'INV-'+i,amount:52.2,currency:'USD'})),salesman:'Example',submittedBy:'Test',arUSD:167.1,arPhysicalUSD:100,arPhysicalKHR:271766,closingRate:4050.157146,method:'Hand Cash to Accountant',salesStatus:'Pending',arStatus:'Processing',arLines:[{requestId:'ARR-00038',status:'Processing',amount:52.2,currency:'USD'},{requestId:'ARR-00040',status:'Processing',amount:114.9,currency:'USD'}]}]}:n.includes('expense')?[{expenseId:'EXP-000086',description:'Expense A',currency:'KHR',amount:80000,amountUSD:19.7,exchangeRate:4060},{expenseId:'EXP-000087',description:'Expense B',currency:'KHR',amount:8000,amountUSD:1.97,exchangeRate:4060}]:[]}</script><script src="closing-receipts-v1.js"></script>""")
(out/'test.html').write_text("""<!doctype html><meta charset=utf-8><style>iframe{height:620px;border:0}</style><div id=results></div><iframe width=320 src='mobile.html'></iframe><iframe width=390 src=user.html></iframe><iframe width=768 src=user.html></iframe><iframe width=1000 src=receipt.html></iframe>
<script>
function report(t){results.innerText+=t+' | '}
setTimeout(async()=>{
try{
const [e,a,b,r]=Array.from(document.querySelectorAll('iframe'),x=>x.contentDocument)
for(let d of [a,b]){d.querySelector('.user').click();await new Promise(res=>setTimeout(res,100));d.querySelector('.group-row').click();report('Editor '+d.documentElement.scrollWidth+' / '+d.documentElement.clientWidth+' • '+d.querySelectorAll('.perm').length+' grants')}
const w=r.defaultView;w.BBClosingReceiptV1.showSubmitted('DCC-1');await new Promise(res=>setTimeout(res,100));let drawn=[];
const proto=w.CanvasRenderingContext2D.prototype,original=proto.fillText;
proto.fillText=function(value,x,y,...rest){if(y>0&&y<this.canvas.height)drawn.push(value);return original.call(this,value,x,y,...rest)};
let files=await w.BBClosingReceiptV1.renderPages(r.querySelector('#bbReceiptPaper'),'sample');report('PNG '+files.map(f=>f.size));
if(files.length!==1||!['EXP-000086','EXP-000087','Submitted by / signature','Salesman / signature'].every(t=>drawn.includes(t)))throw Error('Incomplete receipt');
const bitmap=await createImageBitmap(files[0]);report('Single receipt '+bitmap.width+'x'+bitmap.height);
if(bitmap.width<=bitmap.height)throw Error('Expected landscape');bitmap.close();
const long=r.querySelector('#bbReceiptPaper').cloneNode(true),tbody=long.querySelector('tbody');
for(let i=0;i<36;i++)tbody.insertBefore(tbody.rows[0].cloneNode(true),tbody.lastElementChild);
if((await w.BBClosingReceiptV1.renderPages(long,'long')).length!==1)throw Error('Long receipt split');
report('39 sales fit');proto.fillText=original;r.querySelector('#bbReceiptClose').click();r.querySelector('#bbClosingReceiptsBtn').click();await new Promise(res=>setTimeout(res,100));r.querySelector('[data-receipt-index]').click();await new Promise(res=>setTimeout(res,100));report('History '+r.querySelector('#bbReceiptPaper dd').textContent)
const sent=[];
w.fetch=async(url,{body})=>{
 if(!url.endsWith('/bb-closing-receipt-telegram')||body.get('receiptId')!=='DCC-1')throw Error('Endpoint');
 if(body.get('action')==='options')return w.Response.json({success:true,options:[{kind:'personal',key:'P',label:'My Telegram'},{kind:'location',key:'L',label:'Daily Sale group'}]});
 if(body.get('image').type!=='image/png'||!body.get('image').size)throw Error('No PNG');
 sent.push(body.get('destination')+body.get('page'));return w.Response.json({success:true,sent:true,page:Number(body.get('page'))});
};
const pause=()=>new Promise(res=>setTimeout(res,40));
async function exercise(index){
 r.querySelector('#bbReceiptShare').click();await pause();
 const pane=r.querySelector('#bbTgPane'),button=pane.querySelector('button');
 if(pane.hidden||!button.disabled||pane.querySelectorAll('input').length!==2)throw Error('Missing destination picker '+r.querySelector('#bbReceiptNotice').textContent);
 pane.querySelectorAll('input')[index].click();button.click();button.click();
 for(let n=0;n<100&&r.querySelector('#bbReceiptShare').disabled;n++)await pause();
 report(r.querySelector('#bbReceiptNotice').textContent);
}
if(location.hostname==='app.bigbrother.test')w.BBDailyCashMobileAdapter=w.BBDailyCashAdapter;
await exercise(0);w.BBClosingReceiptV1.showSubmitted('DCC-1');await pause();await exercise(1);
report('Deliveries '+sent.join(','));
w.BBDailyCashMobileAdapter=w.BBDailyCashAdapter;
if(location.hostname!=='app.bigbrother.test'){
Object.defineProperty(w.navigator,'canShare',{value:()=>true});
Object.defineProperty(w.navigator,'share',{value:async data=>report('Mobile picker '+data.files.length)});
r.querySelector('#bbReceiptShare').click();
for(let n=0;n<100&&!results.innerText.includes('Mobile picker');n++)await pause();}
let d=e.querySelector('iframe').contentDocument;report('Expense '+d.documentElement.scrollWidth+'/'+d.documentElement.clientWidth);d.querySelector('#paymentMethod+.mobile-choice').click();let option=[...d.querySelectorAll('dialog section button')].find(el=>el.innerText.includes('Salesman Daily'));option.click();report('Salesman '+!d.querySelector('#salesmanCashSourceWrap').hidden)
}catch(e){report(e.stack)}
},2500)</script>""")

os.chdir(out)
with sync_playwright() as pw:
 browser=pw.chromium.launch(executable_path=shutil.which('google-chrome'))
 for origin in ['https://app.bigbrother.test','https://pwa.example.test']:
  page=browser.new_page()
  def fixtures(route):
   url=route.request.url
   name=url.split('?')[0].split('/')[-1]
   if url.startswith(origin+'/') and P(name).is_file():
    route.fulfill(path=P(name))
   else:
    route.abort()
  page.route('**/*',fixtures)
  page.on('pageerror',lambda e:print('Page error',e))
  page.goto(origin+'/test.html')
  try:page.wait_for_function("document.querySelector('#results').innerText.includes('Salesman true')",timeout=11000)
  finally:
   result=page.locator('#results').inner_text()
   print(result)
   print(page.frames[2].locator('body').inner_text()[:600])
  assert 'Editor 390 / 390' in result and 'Editor 768 / 768' in result
  assert 'History DCC-1' in result and 'Expense 320/320' in result
  assert 'Single receipt 1920x' in result and '39 sales fit' in result
  assert 'Deliveries P1,L1 |' in result and (origin.endswith('bigbrother.test') or 'Mobile picker 1' in result)
  assert 'Sent 1 picture to My Telegram.' in result and 'Sent 1 picture to Daily Sale group.' in result
  page.close()
 credit=browser.new_page(viewport={'width':390,'height':800})
 credit.route('**/*',lambda route:route.abort())
 html=apk.read('assets/big-brother-daily-sale-summary/legacy-google-v1.html').decode()
 credit.set_content(re.sub(r'<script src=.*?</script>','',html).replace('loadInvoices(false);',''))
 credit.add_script_tag(content=apk.read('assets/big-brother-dashboard/security-vendor/html2canvas.min.js').decode())
 assert credit.locator('#sendCreditBtn').count()==1
 result=credit.evaluate("""async()=>{
  const rows=[['USD',80,50],['KHR',250000,150000],['USD',20,0]].map(([currency,grandTotal,outstanding],i)=>({currency,grandTotal,outstanding,invoiceId:'id'+i,invoiceNo:'INV-'+i,invoiceDate:i?'2026-12-22':'2026-12-25',customer:'Sample',batchId:'BAT-1',batchLocationCode:'A',exchangeRate:4000,locationCode:'A',salesperson:'Test'}));
  const g=currentGroup={...calculateGroup(rows),fast:true};
  currentCustomerRows=buildCustomerRows(rows);
  let sent=[],notice='';
  window.confirm=()=>true;window.alert=x=>notice=x;
  api=async v=>{if(v.action==='reportDetail')return {success:true,invoices:rows};sent.push(v);return {message:'ok'}};
  $('sendCreditBtn').disabled=false;
  await shareDailySaleToTelegram(true);
  if(notice!=='ok')throw Error(notice);
  rows.forEach(i=>i.outstanding=0);
  await shareDailySaleToTelegram(true);
  return [sent.length,sent[0].invoiceCount,sent[0].report.kind,sent[0].images[0].data.length>1000,notice];
 }""")
 print('Credit report test',result)
 assert result==[1,2,'credit',True,'No outstanding credit invoices to report.']
 summary=credit.evaluate("""async()=>{
  const rows=Array.from({length:29},(_,i)=>({currency:'USD',grandTotal:85,outstanding:20,invoiceId:'id'+i,invoiceNo:'INV-'+i,invoiceDate:'2026-12-20',customer:'Store '+i,batchId:'BAT-1',batchLocationCode:'A',exchangeRate:4000,locationCode:'A',salesperson:'Test',items:[{productName:'Sample',qty:2,unitPrice:42.5}]}));
  currentGroup={...calculateGroup(rows),fast:true};
  currentCustomerRows=buildCustomerRows(rows);
  let sent=[],notice='',prompt='',sheets=[];
  window.confirm=x=>{prompt=x;return true};window.alert=x=>notice=x;
  api=async v=>{if(v.action==='reportDetail')return {success:true,invoices:rows};sent.push(v);return {message:'ok'}};
  await openSummaryPreview();
  const expected=Array.from(document.querySelectorAll('#summaryPreviewPages .pdf-page'),p=>p.innerHTML);
  closeSummaryPreview();
  const draw=window.html2canvas;
  window.html2canvas=(p,o)=>{sheets.push(p.innerHTML);return draw(p,o)};
  $('shareTelegramBtn').disabled=false;
  await shareDailySaleToTelegram(false);
  if(notice!=='ok')throw Error(notice);
  return [expected.length,JSON.stringify(expected)===JSON.stringify(sheets),sent.length,sent[0].images.length,sent[0].images.every(im=>im.data.length>1000),prompt.includes('2 pictures')];
 }""")
 print('Summary preview parity',summary)
 assert summary==[2,True,1,2,True,True]
 credit.close()
 assert b'bb_invoice_selected_customer_bank_v1' in apk.read('assets/big-brother-invoice-generator/bank-payment-protection-v2.js')
 browser.close()
