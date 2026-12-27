"""Exercise the pinned quantity dialog markup, events and validation offline."""
from pathlib import Path
import re,sys,tempfile,subprocess,shutil
root=Path(sys.argv[1])
for file,width,skin in [('mobile.html',390,'mobile'),('desktop-keyin-parity-v1.js',1366,'desktop-parity')]:
 s=(root/file).read_text()
 pos=s.index("style.id='bb-stock-"+skin+"-ux-v2-style'")
 css=s[s.rindex('const style=',0,pos):s.index('document.head.appendChild(style);',pos)+len('document.head.appendChild(style);')]
 controls=s[s.index("if(!$('bbMobileQtyModal'))"):s.index('function syncProductLauncher()')]
 helpers=s[s.index('function availabilityText(product)'):s.index('function installProductUi()')]
 actions=s[s.index('function openQtyModal(product)'):s.index('function clearManualItemsForContext()' if skin=='mobile' else '// The existing warehouse Select buttons')]
 js=(root/'stock-quantity-picker.js').read_text()+"""
 (async()=>{
 const $=id=>document.getElementById(id),items=[],clean=x=>String(x??'').trim(),number=Number,syncAllV2=()=>{};
 let activeProduct,activeQtyToken,status,scope='W:PP-01';
 const movement=()=> 'BATCH_STOCK',setStatus=x=>status=x;
 const picker=window.BBUnifiedStockPicker=window.BBStockQuantityPicker.create({
   version:()=>2, movement, scope:()=>scope, day:()=> '2026-12-28',readyVersion:async()=>{},
   load:async()=>({A:{quantity:6,inventoryCostVersion:2,lots:[{expiryDate:'2026-12-01',qty:2},{expiryDate:'2027-01-13',qty:4}]}})});
 await picker.prepare();
 """+css+helpers+"\nfunction install(){"+controls+actions+"""
 install();
 const test=(ok,msg)=>{if(!ok)throw Error(msg)};
 activeProduct={productCode:'A',productName:'Milk',unit:'Bottle'};
 openQtyModal(activeProduct);
 const field=$('bbMobileQtyInput'),confirm=$('bbMobileQtyConfirm');
 test(field.max==='4','expiry balance');
 test(field.getClientRects().length && !$('bbMobilePurchasedQty').getClientRects().length && !$('bbMobileZeroQty').getClientRects().length,'cost controls');
 document.querySelector('[data-bb-target="bbMobileQtyInput"][data-bb-step="1"]').click();
 test(field.value==='1','step button');
 field.value='5';confirm.click();test(!items.length && /exceeds/.test(status),'overdraft');
 field.value='2';scope='W:OTHER';confirm.click();test(!items.length && /changed/.test(status),'stale scope');
 scope='W:PP-01';openQtyModal(activeProduct);field.value='1.25';confirm.click();
 test(items.length===1 && items[0].qty===1.25 && !('purchasedQty' in items[0]) && !('zeroCostQty' in items[0]),'quantity payload');
 test($('bbMobileQtyModal').hidden,'close');
 document.body.dataset.result='PASS';
 })().catch(err=>document.body.dataset.result=err.message);
 """
 html="""<!DOCTYPE html><meta http-equiv="Content-Security-Policy" content="default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'"><body class="bb-stock-"""+skin+""""><script>window.onerror=m=>document.body.dataset.result=m;</script><script>"""+js+"</script>"
 with tempfile.TemporaryDirectory() as folder:
  p=Path(folder)/'smoke.html'
  p.write_text(html)
  out=subprocess.run([shutil.which('google-chrome') or 'chromium','--headless','--disable-background-networking','--user-data-dir='+folder+'/browser',f'--window-size={width},900','--dump-dom',p.as_uri()],capture_output=True,text=True,timeout=30)
  result=re.search(r'<body[^>]*data-result="([^"]+)"',out.stdout)
  assert result and result[1]=='PASS',(file,result and result[1],out.stderr[-200:])
  print('PASS stock quantity dialog',file,width)
