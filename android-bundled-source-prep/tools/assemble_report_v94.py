"""Assemble a signed-review input from exact V93 assets and reviewed V70-source DEX.
   The final candidate is NOT a web-only V70 successor. Independent native
   class equivalence and exact reviewed asset checks are required.
"""
import copy,hashlib,json,pathlib,subprocess,sys,tempfile,zipfile
from verify_v70_security_baseline import entries,sha,require,check_payload,patch_manifest
HERE=pathlib.Path(__file__).resolve().parent
BASE_SHA='525673643439ca14e2999271cc234b0074ac481d34cde07d5fa4a906c1ec1725'
base,current,compiled,target=map(pathlib.Path,sys.argv[1:5])
require(sha(current.read_bytes())==BASE_SHA,'Wrong published V93 APK')
original,recent,built=entries(base),entries(current),entries(compiled)
def delta(data):
 return {k:{'before':sha(original[k]) if k in original else None,'after':sha(v)} for k,v in data.items() if k!='AndroidManifest.xml' and original.get(k)!=v}
# Prove starting point is still the exact V70 security baseline, not a relaxed guard.
check_payload(base,current,30093,delta(recent))
pins=json.loads((HERE/'report-output-v94-pins.json').read_text())
require(len(pins)==23 and len({p['path'] for p in pins})==23,'Unexpected reviewed asset count')
updates={}
with tempfile.TemporaryDirectory() as temp:
 folder=pathlib.Path(temp)
 for p in pins:
  n=p['path'];require(n.startswith('assets/') and '..' not in pathlib.PurePosixPath(n).parts,'Invalid approved path')
  require(p['before']==(sha(recent[n]) if n in recent else None),'Unexpected V93 asset: '+n)
  if n in recent:
   f=folder/n;f.parent.mkdir(parents=True,exist_ok=True);f.write_bytes(recent[n])
 subprocess.run(['git','apply','--check',str(HERE/'report-output-v94.patch')],cwd=folder,check=True)
 subprocess.run(['git','apply',str(HERE/'report-output-v94.patch')],cwd=folder,check=True)
 require({str(f.relative_to(folder)) for f in folder.rglob('*') if f.is_file()}=={p['path'] for p in pins},'Unexpected file from patch')
 for p in pins:
  n=p['path'];b=(folder/n).read_bytes();require(sha(b)==p['after'],'Reviewed output hash mismatch: '+n);updates[n]=b
# Compiler-produced native DEX and matching ART profiles only. Everything else
# remains the exact published V93 (manifest version is the only attribute change).
native={'classes.dex','assets/dexopt/baseline.prof','assets/dexopt/baseline.profm'}
require({n for n in built if n.startswith('classes') and n.endswith('.dex')}=={'classes.dex'},'Unexpected DEX count')
for n in native: require(n in recent and n in built,'Missing native entry:'+n);updates[n]=built[n]
updates['AndroidManifest.xml']=patch_manifest(original['AndroidManifest.xml'],30094,'3.0.94-bundled-dev',baseline_code=30070)
with zipfile.ZipFile(current) as orig,zipfile.ZipFile(target,'w',allowZip64=False) as out:
 for info in orig.infolist():out.writestr(copy.copy(info),updates.pop(info.filename,orig.read(info)))
 for n,b in updates.items():require(n not in recent and n.startswith('assets/'),'Unknown new path');out.writestr(n,b,compress_type=zipfile.ZIP_DEFLATED)
final=entries(target)
require(set(final)==set(recent)|{p['path'] for p in pins if p['before'] is None},'Unexpected added/deleted entry')
allowed=native|{'AndroidManifest.xml'}|{p['path'] for p in pins}
require({n for n in final if recent.get(n)!=final[n]}<=allowed,'Unreviewed payload difference')
require(final['classes.dex']==built['classes.dex'] and final['classes.dex']!=recent['classes.dex'],'No native MIME upgrade')
# All immutable V70 vendor bytes/permissions/resources remain identical to V93.
print('PASS V70/V93 original guard, V94 exact asset pins, only reviewed native DEX/profile and version differences')
