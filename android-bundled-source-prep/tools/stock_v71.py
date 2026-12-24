"""Package the two approved Stock Flow web revisions using the verified V70 APK."""
import sys, json, pathlib, copy, zipfile
from verify_v70_security_baseline import BASE_SHA, entries, sha, require, check_payload, patch_manifest
base,flow,plan,target=map(pathlib.Path,sys.argv[1:])
require(sha(base.read_bytes())==BASE_SHA,'Wrong V70 input')
old=entries(base)
sources={'big-brother-stock-managemenet':(flow,'index.html mobile.html mobile-back-sale-edit-v1.js back-sale-prefill-v1.js batch-transfer-prefill-v1.js phone.css lots.css batch-existing-rollover-keyin-v1.js stock-flow.js stock-allocation-prefill-v1.js expiry-lots.js'),
         'big-brother-stock-allocation':(plan,'index.html planner-ui.js back-sale-mobile.html mobile.html batch-transfer-mobile.html batch-transfer.html lots.css planner.css expiry-lots.js back-sale.html')}
updates={}
for repo,(root,files) in sources.items():
    for name in files.split():
        key='assets/'+repo+'/'+name
        data=(root/name).read_bytes()
        if root==flow and name=='index.html':
            data=data.replace(b'https://angsokhey11-cloud.github.io/',b'https://app.bigbrother.test/')
        updates[key]=data
delta={k:{'before':sha(old[k]) if k in old else None,'after':sha(v)} for k,v in updates.items()}
pins=pathlib.Path(__file__).with_name('stock-v71-pins.json')
require(delta==json.loads(pins.read_text()),'Unexpected asset revision')
updates['AndroidManifest.xml']=patch_manifest(old['AndroidManifest.xml'],30071,'3.0.71-bundled-dev',baseline_code=30070)
with zipfile.ZipFile(base) as orig,zipfile.ZipFile(target,'w',allowZip64=False) as out:
    for info in orig.infolist():
        out.writestr(copy.copy(info),updates.pop(info.filename,orig.read(info)))
    for name,data in updates.items():
        out.writestr(name,data,compress_type=zipfile.ZIP_DEFLATED)
check_payload(base,target,30071,delta)
