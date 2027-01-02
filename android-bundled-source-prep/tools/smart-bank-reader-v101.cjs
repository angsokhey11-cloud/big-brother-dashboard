const fs=require('node:fs'),vm=require('node:vm'),assert=require('node:assert/strict'),path=require('node:path');
const html=fs.readFileSync(process.argv[2]||path.join(__dirname,'../build/web/big-brother-admin-work/bank-register.html'),'utf8');
assert(!html.includes('← Admin Work'));
assert(html.includes('id="noticeText"')&&html.includes('id="readTransaction"'));
const script=html.match(/<script>\s*([\s\S]*?)<\/script>/)[1];
const makeOption=(label,value)=>({value:String(value),label,dataset:{}});
function el(){
 let value='',options=[],selectedIndex=-1,markup='';
 const e={dataset:{},style:{},hidden:false,disabled:false,textContent:'',className:'',addEventListener(){},querySelectorAll(){return []},replaceChildren(){options=[];selectedIndex=-1;value=''},add(o){options.push(o);if(selectedIndex<0)e.selectedIndex=0;}};
 Object.defineProperties(e,{
  value:{get:()=>options.length?options[selectedIndex]?.value||'':value,set:v=>{value=String(v);if(options.length)selectedIndex=options.findIndex(o=>o.value===value);}},
  options:{get:()=>options,set:v=>{options=v;selectedIndex=v.length?0:-1}},
  selectedIndex:{get:()=>selectedIndex,set:i=>{selectedIndex=i;value=options[i]?.value||''}},
  selectedOptions:{get:()=>selectedIndex>=0?[options[selectedIndex]]:[]},
  innerHTML:{get:()=>markup,set:v=>{markup=v;if(v.startsWith('<option')){options=[...v.matchAll(/<option value="([^"]*)"(?: data-identity="([^"]*)" data-bank="([^"]*)")?>([^<]*)<\/option>/g)].map(x=>({value:x[1],label:x[4],dataset:{identity:x[2],bank:x[3]}}));selectedIndex=options.length?0:-1;value=options[0]?.value||'';}}}
 });
 return e;
}
class FakeDate extends Date { static now(){return Date.parse('2026-12-30T12:00:00Z')} }
const customer1={customer_id:'C-1',customer_name:'Demo Cafe',location_code:'PP-01'},customer2={customer_id:'C-2',customer_name:'Demo Outlet',location_code:'SR-01'};
const identity=(id,customer,name='DEMO PAYER',aliases=[])=>({identity_id:id,customer_id:customer,active:true,account_holder_name:name,alternative_names:aliases,bank_name:'Sending Bank'});
const notices={
 aba:'$76.00 paid by DEMO PAYER (****1234) on Dec 30, 2026, 10:27 AM via ABA KHQR\nTrx. ID: DEMO-123456',
 acleda:'បានទទួល 10000 រៀល ពី 12***12345 DEMO PAYER, ថ្ងៃទី 30 ខែធ្នូ ឆ្នាំ 2026 លេខយោង: ACLEDA-001',
 khqr:'លោកអ្នកបានទទួលប្រាក់ចំនួន 25.50 ដុល្លារ ពីឈ្មោះ DEMO PAYER តាមការស្កេន KHQR ថ្ងៃទី 30 ខែធ្នូ ឆ្នាំ 2026 Hash: 1234ABCD STAND: 123456',
 generic:'$50 from DEMO PAYER\nDate: 30-Dec-2026\nTransaction ID: MANUAL-001\nReceiving bank: ABA',
 partial:'$50 from DEMO PAYER',
};
function context(kind='individual'){
 const els={},$=id=>els[id]??(els[id]=el());
 $('bankName').options=[...html.match(/<select id="bankName" required>([\s\S]*?)<\/select>/)[1].matchAll(/<option value="([^"]*)">([^<]*)<\/option>/g)].map(x=>makeOption(x[2],x[1]));
 $('bank').options=[makeOption('Select','')];
 for(const field of ['currency','invoiceCurrency']){$(field).options=['','USD','KHR'].map(x=>makeOption(x,x));$(field).value='USD'}
 const list=[customer1,customer2],ids=kind==='ambiguous'||kind==='wallet'?[identity(1,'C-1'),identity(2,'C-2')]:kind==='identity-ambiguous'?[identity(1,'C-1'),identity(3,'C-1')]:kind==='alias'?[identity(1,'C-1','REGISTERED NAME',['DEMO PAYER'])]:[identity(1,'C-1')];
 const groups=kind==='wallet'?[{id:'G-1',name:'Demo Group',members:['C-1','C-2']}]:[];
 const calls=[],conf=[];let status='NEW';
 const win={BBAdminWorkAdapter:{rpc:async(name,args)=>{calls.push({name,args});if(name==='bb_bank_reregistration_status_v1')return{status,transactionId:args.p_transaction_id};if(name==='bb_bank_verify_outlet_candidates_v1')return list.filter(c=>ids.some(r=>r.customer_id===c.customer_id)).map(c=>({customerId:c.customer_id,name:c.customer_name,location:c.location_code,usd:100,khr:0}));if(name==='bb_wallet_admin'||name==='bb_bank_register_invoice_tx_v4'||name==='bb_bank_verify_split_v1')return{success:true};throw Error('Unexpected RPC '+name)}},bbConfirm:async msg=>{conf.push(msg);return true}};
 const inject='customers='+JSON.stringify(list)+';identities='+JSON.stringify(ids)+';walletGroups='+JSON.stringify(groups)+';readerReady=true;window.__reader={parseNotice,singleNotice,matchNoticePayer,readTransaction};';
 vm.runInNewContext(script.replace(/\ninit\(\);\n/,'\n'+inject+'\n'),{console,document:{getElementById:$},window:win,Option:function(label,value){return makeOption(label,value)},Date:FakeDate,setTimeout,clearTimeout,confirm:()=>true});
 const settle=()=>new Promise(r=>setImmediate(r));
 const read=async text=>{$('noticeText').value=text;$('readTransaction').onclick();await settle();};
 return {$,calls,conf,read,api:win.__reader,setStatus:v=>status=v};
}
(async()=>{
 const x=context();
 await x.read(notices.aba);
 assert.equal(x.$('bankName').value,'ABA KHQR');assert.equal(x.$('amount').value,'76');assert.equal(x.$('receivedDate').value,'2026-12-30');assert.equal(x.$('transaction').value,'DEMO-123456');assert.equal(x.$('customer').value,'Demo Cafe [C-1] · PP-01');assert.equal(x.$('bank').selectedOptions[0].dataset.identity,'1');assert.equal(x.$('wallet').value,'');assert.equal(x.conf.length,0);
 assert(x.calls.every(c=>['bb_bank_reregistration_status_v1','bb_bank_verify_outlet_candidates_v1'].includes(c.name)));
 await x.$('verify').onclick();assert(x.calls.some(c=>c.name==='bb_bank_register_invoice_tx_v4'&&c.args.p_bank_name==='ABA KHQR'&&c.args.p_amount===76));assert.equal(x.$('noticeText').value,'');
 const wallet=context('wallet');await wallet.read(notices.aba);assert.equal(wallet.$('wallet').value,'G-1');assert.equal(wallet.$('walletBox').hidden,false);assert(wallet.$('noticeStatus').textContent.includes('Shared wallet matched: Demo Group'));await wallet.$('verify').onclick();assert(wallet.calls.some(c=>c.name==='bb_wallet_admin'&&c.args.p.op==='register'&&c.args.p.gid==='G-1'&&c.args.p.args.p_payer_identity_id===1));assert(wallet.conf[0].includes('Shared · Demo Group'));
 const alias=context('alias');await alias.read(notices.aba);assert.equal(alias.$('bank').value,'REGISTERED NAME');
 const ambiguous=context('ambiguous');await ambiguous.read(notices.aba);assert.equal(ambiguous.$('customer').value,'');assert(ambiguous.$('noticeStatus').textContent.includes('outside a single shared wallet'));
 const identityAmb=context('identity-ambiguous');await identityAmb.read(notices.aba);assert.equal(identityAmb.$('customer').value,'Demo Cafe [C-1] · PP-01');assert.equal(identityAmb.$('bank').value,'');
 const y=context();
 await y.read(notices.acleda);assert.equal(y.$('bankName').value,'ACLEDA');assert.equal(y.$('amount').value,'10000');assert.equal(y.$('currency').value,'KHR');assert.equal(y.$('invoiceCurrency').value,'KHR');assert.equal(y.$('transaction').value,'ACLEDA-001');assert.equal(y.$('receivedDate').value,'2026-12-30');
 await y.read(notices.khqr);assert.equal(y.$('bankName').value,'KHQR');assert.equal(y.$('amount').value,'25.5');assert.equal(y.$('transaction').value,'1234ABCD');assert.equal(y.$('currency').value,'USD');assert.equal(y.$('receivedDate').value,'2026-12-30');
 await y.read(notices.khqr.replace('Hash: 1234ABCD ',''));assert.equal(y.$('transaction').value,'');assert(y.$('noticeStatus').textContent.includes('never use a QR STAND number'));
 await y.read(notices.generic);assert.equal(y.$('bankName').value,'ABA');assert.equal(y.$('transaction').value,'MANUAL-001');assert.equal(y.$('receivedDate').value,'2026-12-30');
 await y.read(notices.partial);assert.equal(y.$('amount').value,'50');assert.equal(y.$('transaction').value,'');assert.equal(y.$('bankName').value,'');assert.equal(y.$('receivedDate').value,'');
 await y.read(notices.aba.replace('DEMO PAYER','UNKNOWN SENDER'));assert.equal(y.$('customer').value,'');assert.equal(y.$('bank').value,'');
 await y.read(notices.aba);await y.read(notices.aba+'\n'+notices.aba.replace('DEMO-123456','DEMO-123457'));assert(y.$('noticeStatus').textContent.includes('More than one'));await y.$('verify').onclick();assert(y.$('message').textContent.includes('Read the pasted notice first'));
 const z=context();await z.read(notices.aba.replace('Dec 30, 2026','Dec 30, 2025'));assert.equal(z.$('receivedDate').value,'2025-12-30');await z.read(notices.aba.replace('Dec 30, 2026,','Dec 30,'));assert.equal(z.$('receivedDate').value,'2026-12-30');assert(z.$('noticeStatus').textContent.includes('did not state a year'));
 z.setStatus('ACTIVE');await z.read(notices.aba);await z.$('verify').onclick();assert(z.$('message').textContent.includes('registration blocked'));assert(!z.calls.some(c=>c.name==='bb_bank_register_invoice_tx_v4'));
 // Regression: a December notice read after Cambodian New Year belongs to the previous year.
 FakeDate.now=()=>Date.parse('2026-12-31T17:00:00Z');
 const rollover=context();
 await rollover.read(notices.aba.replace('Dec 30, 2026,','Dec 31,'));
 assert.equal(rollover.$('receivedDate').value,'2026-12-31');
 assert(rollover.$('noticeStatus').textContent.includes('did not state a year'));
 await rollover.read(notices.aba.replace('Dec 30, 2026,','Jan 1,'));
 assert.equal(rollover.$('receivedDate').value,'2027-01-01');
 await rollover.read(notices.aba.replace('Dec 30, 2026,','Dec 31, 2027,'));
 assert.equal(rollover.$('receivedDate').value,'');
 assert(!rollover.calls.some(c=>c.name==='bb_bank_register_invoice_tx_v4'||c.name==='bb_wallet_admin'));
 console.log('PASS: ABA, ACLEDA, Khmer KHQR, generic, alias, shared wallet, unresolved payer, ambiguity, stale fields, actual reference, incomplete notices, date year, duplicate protection and manual confirmation.');
})().catch(e=>{console.error(e);process.exit(1)});
