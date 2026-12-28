"""Read-only package inspection. No release credentials, uploads, or installed app writes."""
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
from validate import validate
import argparse,hashlib,json,os,subprocess,tempfile,zipfile,sys
from package_review import android_review, windows_review
root=Path(__file__).resolve().parents[1]
pins=json.loads((root/'native/source-revisions.json').read_text())
manifest=json.loads((root/'client-candidate-overlay-manifest.json').read_text())
def run(*cmd,**kw):
 return subprocess.run(cmd,check=True,**kw)
def blob(data):
 return hashlib.sha1(b'blob '+str(len(data)).encode()+b'\0'+data).hexdigest()
def fetch(repo):
 folder=src/repo
 folder.mkdir(parents=True)
 def git(*args):
  run('git','-C',folder,*args)
 git('init','-q')
 git('remote','add','origin','https://github.com/angsokhey11-cloud/'+repo+'.git')
 git('fetch','-q','--depth=1','origin',pins[repo])
 files=[x['path'] for x in manifest if x['repository']==repo and x['sourceBlob']]
 if repo=='big-brother-dashboard': files+=['mobile.html','sw.js']
 if repo=='big-brother-desktop':
  git('checkout','-q','--detach','FETCH_HEAD')
 else:
  git('checkout','-q','FETCH_HEAD','--',*files)
 print('Verified checkout',repo,pins[repo][:10])
def adapt(platform,base):
 failures=[]
 for item in manifest:
  key=item['repository']+'/'+item['path']
  original=src/key
  current=base/key
  update=overlay/key
  if not item['sourceBlob']:
   if current.exists(): failures.append((key,'new path occupied'))
   else:
    current.parent.mkdir(exist_ok=True,parents=True)
    current.write_bytes(update.read_bytes())
   continue
  if not current.is_file():
   failures.append((key,'absent'))
   continue
  if current.read_bytes()==original.read_bytes():
   current.write_bytes(update.read_bytes())
   continue
  if key=='big-brother-dashboard/mobile.js':
   # Both offline shells rewrite the URL on the same line as this menu label.
   old=b"label:'Pending Borrowed Stock'"
   new=b"label:'Outstanding Stock Loans'"
   data=current.read_bytes()
   expected={'Android':'4b00c318f6927ead57dd6fd0a707e1f252cf7d0c',
             'Windows':'ef5ba84933e5214b2d229c9a6b2debd7baecf044'}
   assert blob(data)==expected[platform]
   assert original.read_bytes().replace(old,new)==update.read_bytes()
   assert data.count(old)==1 and any(b"'stock-pending-borrow'" in line and old in line for line in data.splitlines())
   current.write_bytes(data.replace(old,new))
   continue
  result=subprocess.run(['git','merge-file','-p',current,original,update],capture_output=True)
  if result.returncode:
   failures.append((key,'merge conflict',blob(current.read_bytes())))
   continue
  print(platform,'preserved platform edits',key,blob(current.read_bytes()),blob(result.stdout))
  current.write_bytes(result.stdout)
 for row in failures: print(platform,'REVIEW',*row)
 print(platform,'compatible',len(manifest)-len(failures),'of',len(manifest))
 if not failures: validate(base,manifest,overlay)
 return failures
parser=argparse.ArgumentParser()
parser.add_argument('--platform',choices=['Android','Windows','both'],default='both')
parser.add_argument('--package',action='store_true',help='Build disposable package; never publish or launch it')
args=parser.parse_args()
platforms=['Android','Windows'] if args.platform=='both' else [args.platform]
with tempfile.TemporaryDirectory() as tmp:
 work=Path(tmp)
 src=work/'src'
 overlay=work/'overlay'
 with ThreadPoolExecutor(4) as executor: list(executor.map(fetch,[p for p in pins if p!='big-brother-desktop' or 'Windows' in platforms]))
 run(sys.executable,root/'stage-client-candidate.py',src,overlay)
 assert (overlay/'candidate-overlay-manifest.json').read_bytes()==(root/'client-candidate-overlay-manifest.json').read_bytes()
 for platform in platforms:
  if platform=='Android':
   apk=Path(os.environ['RUNNER_TEMP'])/'BIG-BROTHER-Online-Bundled-DEV-30082.apk'
   assert hashlib.sha256(apk.read_bytes()).hexdigest()=='2d96cfaeceb7ebf408a782f5c50133ce94a99135068e530f08b7e954f71f0039'
   base=work/'android'
   with zipfile.ZipFile(apk) as z:
    for item in manifest:
     rel=item['repository']+'/'+item['path']
     if 'assets/'+rel in z.namelist():
      (base/rel).parent.mkdir(exist_ok=True,parents=True)
      (base/rel).write_bytes(z.read('assets/'+rel))
  else:
   desktop=src/'big-brother-desktop'
   run(sys.executable,'tools/bundle_web.py',cwd=desktop)
   base=desktop/'build/web'
  if adapt(platform,base): raise SystemExit('Review incompatible assets before packaging')
  if os.name!='nt':
   run(sys.executable,root/'tests/stock-browser.py',base/'big-brother-stock-managemenet')
   run(sys.executable,root/'tests/browser-smoke.py',base)
   run(sys.executable,root/'tests/count-browser.py',base/'big-brother-stock-managemenet')
   run('node',root/'tests/count-income-ui.mjs',base)
  if platform=='Windows' and os.name!='nt':
   pwa=work/'pwa-overlay'
   run(sys.executable,root/'stage-pwa-candidate.py',src,pwa)
   run('node',root/'tests/pwa-cache.mjs',pwa/'big-brother-dashboard')
  if args.package:
   if platform=='Android': android_review(apk,base,manifest,work)
   else: windows_review(desktop,base,manifest)
