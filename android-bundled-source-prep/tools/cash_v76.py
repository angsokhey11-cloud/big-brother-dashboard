"""Build from the signed V75 accounting payload, checking all changes against V70."""
import sys, json, pathlib, copy, zipfile, subprocess, re
from verify_v70_security_baseline import entries, sha, require, check_payload, patch_manifest
base,current,target=map(pathlib.Path,sys.argv[1:])
here=pathlib.Path(__file__).parent
pins=json.loads((here/'cash-v76-pins.json').read_text())
require(sha(current.read_bytes())=='c24d857e11eb1e5a0f17cdf252cc7ad5a99a4a19952409b7b9c0b6f5f39f8075','Wrong V75 APK')
old=entries(base)
recent=entries(current)
allowed=set(json.loads((here/'stock-v72-pins.json').read_text()))|{'assets/'+p for p in json.loads((here/'cash-v73-pins.json').read_text())}
delta={k:{'before':sha(old[k]) if k in old else None,'after':sha(v)} for k,v in recent.items() if k!='AndroidManifest.xml' and old.get(k)!=v}
require(set(delta)<=allowed,'Unexpected V75 changes')
check_payload(base,current,30075,delta)
updates={}
for path,digest in pins.items():
    key='assets/'+path
    data=pathlib.Path(path).read_bytes()
    require(sha(data)==digest,'Source digest mismatch '+path)
    data=data.replace(b'https://angsokhey11-cloud.github.io/',b'https://app.bigbrother.test/')
    if path.endswith('/legacy-google-v1.html'):
        a,b=b'<script src=',b'const SALES_API='
        prev=recent[key]
        data=data[:data.index(a)]+prev[prev.index(a):prev.index(b)]+data[data.index(b):]
    if path.startswith('big-brother-invoice-generator/') and path.endswith('.html'):
        data=recent[key].replace(b'20261220-consolidated-wallet1',b'20261225-customer-wallet2')
    if path.endswith('.js'):
        subprocess.run(['node','--check'],input=data,check=True)
    if path.endswith('.html'):
        for script in re.findall(rb'<script[^>]*>(.*?)</script>',data,re.S|re.I):
            if script.strip():subprocess.run(['node','--check'],input=script,check=True)
    if key not in old or data!=old[key]:
        delta[key]={'before':sha(old[key]) if key in old else None,'after':sha(data)}
    if recent.get(key)!=data:updates[key]=data
    print(path,sha(data))
require(b'sendCreditBtn' in updates['assets/big-brother-daily-sale-summary/legacy-google-v1.html'],'Missing credit report')
require(b'bb_invoice_selected_customer_bank_v1' in updates['assets/big-brother-invoice-generator/bank-payment-protection-v2.js'],'Missing selected balance')
pathlib.Path('delta.json').write_text(json.dumps(delta))
updates['AndroidManifest.xml']=patch_manifest(old['AndroidManifest.xml'],30076,'3.0.76-bundled-dev',baseline_code=30070)
with zipfile.ZipFile(current) as orig,zipfile.ZipFile(target,'w',allowZip64=False) as out:
    for info in orig.infolist():
        out.writestr(copy.copy(info),updates.pop(info.filename,orig.read(info)))
    for name,data in updates.items():out.writestr(name,data,compress_type=zipfile.ZIP_DEFLATED)
check_payload(base,target,30076,delta)
