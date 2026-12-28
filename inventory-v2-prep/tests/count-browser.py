"""Exercise the actual count dialog controls with offline synthetic RPC transport."""
from pathlib import Path
import re,sys,tempfile,subprocess,shutil,os
root=Path(sys.argv[1])
s=(root/'adjustment.html').read_text()
markup=re.search(r'<dialog id="countAdjustDialog".*?</dialog>',s,re.S)[0]
css=s[s.index('#expiryAdjustBtn[hidden]'):s.index('</style>',s.index('#expiryAdjustBtn[hidden]'))]
actions=s[s.index('let countRequest=null'):s.index('function fillSelectors()')]
js="""
(async()=>{
const $=id=>document.getElementById(id),v2=()=>true,qty=v=>Number(v).toLocaleString('en-US',{maximumFractionDigits:4}),expiryDate=v=>v,requestId=()=>String(Date.now());
let snapshot={locationCode:'PP-01',locationName:'Test Warehouse',canAdjustExpiry:true,products:[{productCode:'A',productName:'Milk',unit:'Bottle',averageCost:2,expiryLots:[{expiryDate:'2027-01-13',qty:5}]},{productCode:'B',productName:'New milk',averageCost:null,expiryLots:[]}]},selected=snapshot.products[0],calls=[],fail=true,status='';
const loadSnapshot=async()=>{},setStatus=s=>status=s;
window.confirm=()=>true;
window.BBStockAdapter={rpc:async(name,args)=>{if(name!=='bb_stock_save_adjustment')throw Error('RPC');calls.push(args.p_payload);if(fail)throw Error('network retry');return {success:true,auditId:9,valueDeltaUSD:-4}}};
"""+actions+"""
const test=(ok,msg)=>{if(!ok)throw Error(msg)};
const open=()=>$('countAdjustBtn').click(),change=(id,val)=>{const e=$(id);e.value=val;e.dispatchEvent(new Event('change'))},input=(id,val)=>{const e=$(id);e.value=val;e.dispatchEvent(new Event('input'))};
open();test(countDialog.open&&$('countAdjustLocation').textContent==='Test Warehouse','open');
change('countAdjustExpiry','2027-01-13');test($('countAdjustQty').value==='5','recorded');
input('countAdjustQty','3');test($('countAdjustSummary').textContent.includes('Difference: -2'),'negative preview');
await $('countAdjustSave').onclick();test(!calls.length,'reason required');
$('countAdjustReason').value='count check';await $('countAdjustSave').onclick();test(calls.length===1&&countDialog.open&&$('countAdjustStatus').textContent.includes('network retry'),'retry');
fail=false;await $('countAdjustSave').onclick();test(calls.length===2&&calls[0].requestId===calls[1].requestId&&calls[1].expectedQty===5&&calls[1].countedQty===3&&calls[1].adjustmentType==='COUNT'&&!countDialog.open,'stable request and save');
open();change('countAdjustProduct','B');change('countAdjustExpiry','new');change('countAdjustNew','2027-02-01');input('countAdjustQty','7');$('countAdjustReason').value='new item found';test(!$('countAdjustCostFields').hidden,'approved cost required');
await $('countAdjustSave').onclick();test(calls.length===2,'block without cost/evidence');$('countAdjustCost').value='1.25';$('countAdjustEvidence').value='approved cost #1';await $('countAdjustSave').onclick();test(calls.length===3&&calls[2].approvedUnitCost===1.25&&calls[2].expectedQty===0&&calls[2].expiryDate==='2027-02-01','approved cost payload');
document.body.dataset.result='PASS';
})().catch(e=>document.body.dataset.result=e.message);
"""
for width in (390,1366):
 with tempfile.TemporaryDirectory() as folder:
  path=Path(folder)/'count.html'
  path.write_text('<!doctype html><meta name="viewport" content="width=device-width"><meta http-equiv="Content-Security-Policy" content="default-src \'none\'; script-src \'unsafe-inline\'; style-src \'unsafe-inline\'"><style>'+css+'</style><body><button id="countAdjustBtn">Count Adjustment</button>'+markup+'<script>'+js+'</script>')
  command=[shutil.which('google-chrome') or shutil.which('chromium'),'--headless','--disable-background-networking','--user-data-dir='+folder+'/browser',f'--window-size={width},900','--dump-dom',path.as_uri()]
  if os.getuid()==0: command.insert(1,'--no-sandbox')
  out=subprocess.run(command,capture_output=True,text=True,timeout=30)
  result=re.search(r'<body[^>]*data-result="([^"]+)"',out.stdout)
  assert result and result[1]=='PASS',(width,result and result[1],out.stderr[-300:])
  print('PASS count adjustment dialog',width)
