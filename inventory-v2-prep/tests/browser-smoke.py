"""Run candidate reversal controls in Chrome with external resources blocked."""
import pathlib, re, shutil, subprocess, sys, tempfile
chrome=shutil.which("google-chrome") or shutil.which("chromium")
html=(pathlib.Path(sys.argv[1])/"big-brother-invoice-reversal/index.html").read_text()
html=re.sub(r'<script\b[^>]*\bsrc\s*=[^>]*>.*?</script>', '',html,flags=re.S|re.I)
test=r"""
const check=(ok,msg)=>{if(!ok)throw Error(msg)};
try{
 const group={lineId:'G',productName:'Milk group',entryType:'GROUP',saleMode:'BATCH',inventoryCostVersion:2,returnBasisReady:true,availableQty:4,soldQty:4,unitPrice:5,returnProducts:[{productCode:'A',productName:'Milk A',qty:2},{productCode:'B',productName:'Milk B',qty:2}]};
 state.lineMap.set('G',group);
 state.postcloseConfig={isPostClose:true,openBatches:[]};
 returnType.value='Partial Reversal';
 productRows.innerHTML=renderProductRow(group);
 const row=productRows.querySelector('tr[data-line-id]');
 const inputs=physicalReturnInputs(row);
 check(inputs.length===2,'SKU inputs');
 check(!/Zero.Cost|Purchased/i.test(row.innerText),'cost selection');
 inputs[0].value='0.1';inputs[1].value='0.2';
 row.querySelectorAll('.postclose-destination').forEach(el=>el.value='WAREHOUSE');
 syncRow(row,true);
 check(collectLines()[0].qty===0.3,'decimal total');
 inputs[0].value='0';syncRow(row,true);
 check(collectLines()[0].destinations.length===1,'partial destination');
 returnType.value='Full Reversal';applyReturnType();
 check(collectLines()[0].qty===4,'full quantity');
 const service={...group,stockTracked:false,lineId:'S',returnProducts:[],entryType:'EXACT'};
 state.lineMap.clear();state.lineMap.set('S',service);
 productRows.innerHTML=renderProductRow(service);
 applyReturnType();
 check(!productRows.querySelector('.postclose-destination') && collectLines()[0].destinations.length===0,'service route');
 document.body.dataset.result='PASS';
}catch(err){document.body.dataset.result='FAIL '+err.message;}
})();
"""
html,n=re.subn(r'\bstart\(\);\s*\}\)\(\);\s*</script>',lambda _:test+'</script>',html)
assert n==1
html='<meta http-equiv="Content-Security-Policy" content="default-src \'none\'; script-src \'unsafe-inline\'; style-src \'unsafe-inline\'"><script>window.BBInvoiceReversalAdapter={};window.onerror=m=>document.body.dataset.result=m;</script>'+html
with tempfile.TemporaryDirectory() as directory:
 page=pathlib.Path(directory)/'candidate.html'
 page.write_text(html)
 for width in [390,1366]:
  proc=subprocess.run([chrome,'--headless','--disable-gpu','--disable-background-networking','--user-data-dir='+directory+'/profile',f'--window-size={width},900','--dump-dom',page.as_uri()],capture_output=True,text=True,timeout=30)
  result=re.search(r'<body[^>]*data-result="([^"]+)"',proc.stdout)
  assert result and result[1]=='PASS',(width,result and result[1],proc.stderr[-400:])
  print('PASS Chrome reversal DOM',width)
