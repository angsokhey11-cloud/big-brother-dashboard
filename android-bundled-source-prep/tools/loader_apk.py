"""Build exact scoped mobile invoice loader repair for review from verified signed v3.0.61."""
import hashlib,json,os,pathlib,subprocess,sys,tempfile,zipfile,re
from manifest_version_only import patch_manifest
BASE=30061
PACKAGE='com.bigbrother.online.bundleddev'
BASE_SHA='f515bb5bf148640d7e525a75fa1eb150ee2cd535e0a8e60146b79c062ca68e1f'
config=json.loads(pathlib.Path(__file__).with_name('loader-pins.json').read_text())
mode,baseline,manifest,target,folder=sys.argv[1:6]
folder=pathlib.Path(folder);folder.mkdir(parents=True,exist_ok=True)
def sha(data):return hashlib.sha256(data).hexdigest()
def blob(data):return hashlib.sha1(b'blob '+str(len(data)).encode()+b'\0'+data).hexdigest()
m=json.loads(pathlib.Path(manifest).read_text())
assert m['versionCode']==BASE and m['package']==PACKAGE and m['channel']=='bundled-online-dev'
assert m['name']==f'BIG-BROTHER-Online-Bundled-DEV-{BASE}.apk' and m['size']==pathlib.Path(baseline).stat().st_size
assert sha(pathlib.Path(baseline).read_bytes())==m['sha256']==BASE_SHA
code=int(os.environ['BB_STABLE_VERSION_CODE']);name=os.environ['BB_STABLE_VERSION_NAME']+'-bundled-dev';assert code>BASE
with zipfile.ZipFile(baseline) as old:
 names=old.namelist();assert len(names)==len(set(names))
 assert not any(re.fullmatch(r"META-INF/[^/]+\.(?:SF|RSA|DSA|EC)",p,re.I) for p in names)
 changes={'AndroidManifest.xml':patch_manifest(old.read('AndroidManifest.xml'),code,name,BASE)}
 if mode=='build':
  for p in ['big-brother-stock-allocation/back-sale-mobile.html','big-brother-stock-allocation/mobile.html','big-brother-stock-allocation/batch-transfer.html','big-brother-stock-managemenet/back-sale-prefill-v1.js']:
   result=folder/p;result.parent.mkdir(parents=True,exist_ok=True);result.write_bytes(old.read('assets/'+p))

 with tempfile.TemporaryDirectory() as tmp:
  tmp=pathlib.Path(tmp);repos={}
  for path,pin in config['sources'].items():
   asset='assets/'+path
   if pin['before'] is None:assert asset not in names
   else:assert sha(old.read(asset))==pin['before'],path
   result=folder/path
   if mode=='build':
    # Use exact pinned published source, not a floating branch.
    key=(pin['repo'],pin['ref'])
    if key not in repos:
     location=tmp/pin['repo'];subprocess.run(['git','init','-q',str(location)],check=True)
     subprocess.run(['git','-C',str(location),'fetch','--depth=1','https://github.com/angsokhey11-cloud/'+pin['repo']+'.git',pin['ref']],check=True)
     repos[key]=location
    raw=subprocess.check_output(['git','-C',str(repos[key]),'show',pin['ref']+':'+path.split('/',1)[1]])
    assert blob(raw)==pin['blob'],path
    data=raw.replace(b'https://angsokhey11-cloud.github.io/',b'https://app.bigbrother.test/')
    result.parent.mkdir(parents=True,exist_ok=True);result.write_bytes(data)
   else:data=result.read_bytes()
   assert sha(data)==pin['after'],path;changes[asset]=data
  for path,pin in config['patches'].items():
   asset='assets/'+path;before=old.read(asset);assert sha(before)==pin['before'],path
   result=folder/path
   if mode=='build':
    result.parent.mkdir(parents=True,exist_ok=True);result.write_bytes(before)
    subprocess.run(['patch','--batch','--fuzz=0',str(result)],input=pin['diff'].encode(),check=True,capture_output=True)
   data=result.read_bytes();assert sha(data)==pin['after'],path;changes[asset]=data
 for path,data in changes.items():
  if path.endswith('.js'):
   subprocess.run(['node','--check'],input=data,check=True)
  if path.endswith('.html'):
   for script in re.finditer(rb'<script\b([^>]*)>([\s\S]*?)</script\s*>',data,re.I):
    if re.search(rb'\bsrc\s*=',script[1]):continue
    subprocess.run(['node','--check'],input=script[2],check=True)
  if path.startswith('assets/'):assert b'https://angsokhey11-cloud.github.io/' not in data,path
  if path in names:assert data!=old.read(path),path
 # Preserve every native file and all non-reviewed web assets.
 if mode=='build':
  with zipfile.ZipFile(target,'w',allowZip64=False) as z:
   for info in old.infolist():z.writestr(info,changes.get(info.filename,old.read(info.filename)))
   for key in sorted(set(changes)-set(names)):
    z.writestr(key,changes[key],compress_type=zipfile.ZIP_DEFLATED)
 elif mode=='audit':
  with zipfile.ZipFile(target) as final:
   assert len(final.namelist())==len(set(final.namelist()))
   assert set(final.namelist())==set(names)|set(changes)
   for p in final.namelist():
    assert final.read(p)==(changes[p] if p in changes else old.read(p)),p
  print(f'PASS exact {len(changes)}-entry delta; all unrelated payload entries byte-identical')
 else:raise ValueError(mode)
