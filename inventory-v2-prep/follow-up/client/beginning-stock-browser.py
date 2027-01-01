"""Test the exact beginning-stock patch against a pinned source blob in Chrome.
Only synthetic rows; no network or production credentials."""
import pathlib, re, shutil, subprocess, sys, tempfile
source=pathlib.Path(sys.argv[1]).read_text(encoding='utf-8')
button=re.search(r'<button class="btn" id="bbBeginningStockBtn"[^>]*>.*?</button>',source,re.S)[0]
css=re.search(r'<style>\s*#bbBeginningStockBtn\[hidden\].*?</style>',source,re.S)[0]
dialog=re.search(r'<dialog id="bbBeginningStockDialog".*?</dialog>',source,re.S)[0]
script=re.search(r'/\* Accounting-date beginning stock; admin capability supplied by server\. \*/.*?bbOpeningMonth\.addEventListener\(\x27change\x27,bbOpeningLoad\);',source,re.S)[0]
assert "data.canViewBeginningStock!==true" in source
mock=r"""
const $=id=>document.getElementById(id);
let fail=false,lastRequest;
async function rpc(name,args){
 lastRequest={name,args};
 if(fail)throw Error('Beginning stock report access denied');
 return {monthStart:args.p_month,hasQuantityIssues:true,hasPartialHistoricalValues:true,rows:[
  {product_code:'TEST',product_name:'Synthetic product',warehouse_qty:-2,batch_qty:5,damage_qty:1,good_value_usd:4,damage_value_usd:null,total_value_usd:null,basis_status:'LEGACY_RECORDED_PARTIAL_VALUE',has_quantity_issue:true},
  {product_code:'TEST2',product_name:'Other synthetic product',warehouse_qty:10,batch_qty:0,damage_qty:0,good_value_usd:12,damage_value_usd:0,total_value_usd:12,basis_status:'LEGACY_RECORDED_PARTIAL_VALUE',has_quantity_issue:false}
 ]};
}
"""
test=r"""
(async()=>{
 const check=(x,msg)=>{if(!x)throw Error(msg)};
 try{
  check($('bbBeginningStockBtn').hidden,'Initially hidden');
  $('bbBeginningStockBtn').hidden=false;
  $('bbBeginningStockBtn').click();
  await new Promise(r=>setTimeout(r,0));
  check(bbOpeningDialog.open,'Dialog opens');
  check($('bbBeginningStockRows').rows.length===2,'Two rows');
  check($('bbBeginningStockRows').rows[0].dataset.issue==='true','Negative flagged');
  check($('bbBeginningStockRows').rows[0].cells[7].textContent==='—','No fabricated total');
  check($('bbBeginningStockTotals').rows[0].cells[7].textContent==='—','Unknown aggregate');
  check(bbOpeningStatus.textContent.includes('negative'),'Warning');
  bbOpeningMonth.value='2026-12';bbOpeningMonth.dispatchEvent(new Event('change'));
  await new Promise(r=>setTimeout(r,0));
  check(lastRequest.name==='bb_inventory_month_beginning_report'&&lastRequest.args.p_month==='2026-12-01','Accounting date');
  check(bbOpeningStatus.textContent.includes('01-Dec-2026'),'Date format');
  check(document.documentElement.scrollWidth<=innerWidth,'Page does not overflow');
  const rect=bbOpeningDialog.getBoundingClientRect();
  check(rect.left>=0&&rect.right<=innerWidth&&rect.top>=0&&rect.bottom<=innerHeight,'Dialog fits viewport');
  fail=true;await bbOpeningLoad();
  check(bbOpeningStatus.textContent.includes('access denied'),'Permission error');
  check($('bbBeginningStockRows').rows.length===0,'Stale data cleared');
  $('bbBeginningStockClose').click();check(!bbOpeningDialog.open,'Close');
  document.body.dataset.result='PASS';
 }catch(e){document.body.dataset.result='FAIL '+e.message;}
})();
"""
html='<!doctype html><html><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><meta http-equiv="Content-Security-Policy" content="default-src \'none\'; script-src \'unsafe-inline\'; style-src \'unsafe-inline\'">'+css+'</head><body>'+button+dialog+'<script>'+mock+script+test+'</script></body></html>'
chrome=shutil.which('google-chrome') or shutil.which('chromium')
assert chrome,'Chrome executable missing'
with tempfile.TemporaryDirectory() as temp:
 page=pathlib.Path(temp)/'beginning-stock.html';page.write_text(html,encoding='utf-8')
 for width in [390,1366]:
  p=subprocess.run([chrome,'--headless','--no-sandbox','--disable-gpu','--disable-background-networking','--user-data-dir='+temp+'/profile-'+str(width),f'--window-size={width},900','--virtual-time-budget=2000','--dump-dom',page.as_uri()],capture_output=True,text=True,timeout=45)
  result=re.search(r'<body[^>]*data-result="([^"]+)"',p.stdout)
  assert result and result[1]=='PASS',(width,result and result[1],p.stderr[-500:])
  print('PASS Chrome beginning stock dialog',width)
