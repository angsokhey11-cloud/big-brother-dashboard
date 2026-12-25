"""Build from the signed V76 accounting payload, checking all changes against V70."""
import sys, json, pathlib, copy, zipfile, subprocess, re
from verify_v70_security_baseline import entries, sha, require, check_payload, patch_manifest
base,current,target=map(pathlib.Path,sys.argv[1:])
here=pathlib.Path(__file__).parent
pins=json.loads((here/'cash-v77-pins.json').read_text())
require(sha(current.read_bytes())=='30ffa4e4accd6a5d64f8684243e5b3426664056a79e682106844101372363b6e','Wrong V76 APK')
old=entries(base)
recent=entries(current)
allowed=set(json.loads((here/'stock-v72-pins.json').read_text()))|{'assets/'+p for p in json.loads((here/'cash-v73-pins.json').read_text())}
allowed.update('assets/'+p for p in json.loads((here/'cash-v76-pins.json').read_text()))
delta={k:{'before':sha(old[k]) if k in old else None,'after':sha(v)} for k,v in recent.items() if k!='AndroidManifest.xml' and old.get(k)!=v}
require(set(delta)<=allowed,'Unexpected V76 changes')
check_payload(base,current,30076,delta)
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
require(b'creditPages(report,credit):buildDailySalePdfPages()' in updates['assets/big-brother-daily-sale-summary/legacy-google-v1.html'],'Missing summary preview renderer')
pathlib.Path('delta.json').write_text(json.dumps(delta))
updates['AndroidManifest.xml']=patch_manifest(old['AndroidManifest.xml'],30077,'3.0.77-bundled-dev',baseline_code=30070)
with zipfile.ZipFile(current) as orig,zipfile.ZipFile(target,'w',allowZip64=False) as out:
    for info in orig.infolist():
        out.writestr(copy.copy(info),updates.pop(info.filename,orig.read(info)))
    for name,data in updates.items():out.writestr(name,data,compress_type=zipfile.ZIP_DEFLATED)
check_payload(base,target,30077,delta)
