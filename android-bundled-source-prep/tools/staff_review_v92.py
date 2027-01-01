"""V92: only the reviewed Staff Request review UI delta on published V91."""
import copy,json,pathlib,subprocess,sys,tempfile,zipfile
from verify_v70_security_baseline import entries,sha,require,check_payload,patch_manifest
HERE=pathlib.Path(__file__).resolve().parent
V91_SHA='248febacc3cb835ed03c6016bc8cb81353f0c5385e8fd53611d5d80da60c490f'
base,current,target=map(pathlib.Path,sys.argv[1:4])
require(sha(current.read_bytes())==V91_SHA,'Wrong published V91 APK')
original,recent=entries(base),entries(current)
def delta(data):
 return {k:{'before':sha(original[k]) if k in original else None,'after':sha(v)} for k,v in data.items() if k!='AndroidManifest.xml' and original.get(k)!=v}
check_payload(base,current,30091,delta(recent))
pins=json.loads((HERE/'staff-review-v92-pins.json').read_text())
require(len(pins)==23 and len({p['path'] for p in pins})==23,'Unexpected reviewed asset count')
updates={}
with tempfile.TemporaryDirectory() as temp:
 folder=pathlib.Path(temp)
 for p in pins:
  n=p['path']
  require(n.startswith(('assets/big-brother-admin-work/','assets/big-brother-dashboard/')) and n in recent and '..' not in pathlib.PurePosixPath(n).parts,'Invalid approved path: '+n)
  require(sha(recent[n])==p['before'],'Unexpected V91 asset: '+n)
  f=folder/n;f.parent.mkdir(parents=True,exist_ok=True);f.write_bytes(recent[n])
 subprocess.run(['git','apply','--check',str(HERE/'staff-review-v92.patch')],cwd=folder,check=True)
 subprocess.run(['git','apply',str(HERE/'staff-review-v92.patch')],cwd=folder,check=True)
 require({str(f.relative_to(folder)) for f in folder.rglob('*') if f.is_file()}=={p['path'] for p in pins},'Unexpected file from patch')
 for p in pins:
  n=p['path'];b=(folder/n).read_bytes()
  require(sha(b)==p['after'],'Reviewed output hash mismatch: '+n)
  updates[n]=b
updates['AndroidManifest.xml']=patch_manifest(original['AndroidManifest.xml'],30092,'3.0.92-bundled-dev',baseline_code=30070)
with zipfile.ZipFile(current) as orig,zipfile.ZipFile(target,'w',allowZip64=False) as out:
 for info in orig.infolist():out.writestr(copy.copy(info),updates.pop(info.filename,orig.read(info)))
require(not updates,'Unexpected new asset')
final=entries(target)
require({k for k in final if recent.get(k)!=final[k]}=={'AndroidManifest.xml'}|{p['path'] for p in pins},'Unexpected V91 to V92 delta')
d=delta(final);pathlib.Path('delta.json').write_text(json.dumps(d));check_payload(base,target,30092,d)
print('PASS exact approved Staff Request review UI changes, native V91 differences preserved, immutable V70 baseline')
