"""Exact PSC 2.14 source + label-only patch on the published V85 native app."""
import copy,json,pathlib,subprocess,sys,tempfile,zipfile
from verify_v70_security_baseline import entries,sha,require,check_payload,patch_manifest
HERE=pathlib.Path(__file__).resolve().parent
SOURCE='f502f008840ac1f718a344b21cf3cf419832048c'
V85_SHA='df3b90ed7795e19a8d3da12fd77a7b534a2b58544e1ad89905281ba720440551'
PREFIX='assets/big-brother-dashboard/'
FILES=['physical-stock-control.html','physical-stock-control-v2.js','physical-stock-control-v2.css']
LABEL_FILES=['index.html','mobile-main-menu-stockcontrol-v5.js','mobile-main-menu-v3.js','mobile-sales-support-home.js','mobile.js','offline-test/index.html','offline-test/mobile-main-menu-stockcontrol-v5.js','offline-test/mobile-main-menu-v3.js','offline-test/mobile-sales-support-home.js','offline-test/mobile.js']
def git(folder,*args):
 return subprocess.check_output(['git','-C',str(folder),*args])
def build(base,current,target,src,review=False):
 require(sha(current.read_bytes())==V85_SHA,'Wrong signed V85 package')
 old,recent=entries(base),entries(current)
 def delta(data):return {k:{'before':sha(old[k]) if k in old else None,'after':sha(v)} for k,v in data.items() if k!='AndroidManifest.xml' and old.get(k)!=v}
 check_payload(base,current,30085,delta(recent))
 updates={};pins=[]
 for name in FILES:
  key=PREFIX+name
  data=src[name].replace(b'https://angsokhey11-cloud.github.io',b'https://app.bigbrother.test').replace(b'//angsokhey11-cloud.github.io',b'//app.bigbrother.test')
  updates[key]=data;pins.append({'path':key,'before':sha(recent[key]),'source':sha(src[name]),'after':sha(data)})
 for key in [PREFIX+x for x in LABEL_FILES]+['assets/big-brother-stock-managemenet/pending-borrowed-stock.html']:
  data=recent[key].replace(b'Pending Borrowed Stock',b'Outstanding Stock Loan').replace(b'Outstanding Stock Loans',b'Outstanding Stock Loan')
  require(data!=recent[key],'Expected label missing '+key)
  updates[key]=data;pins.append({'path':key,'before':sha(recent[key]),'after':sha(data)})
 if review:(HERE/'physical-stock-v86-pins.json').write_text(json.dumps(pins,indent=2)+'\n')
 else:require(pins==json.loads((HERE/'physical-stock-v86-pins.json').read_text()),'Reviewed source hash mismatch')
 updates['AndroidManifest.xml']=patch_manifest(old['AndroidManifest.xml'],30086,'3.0.86-bundled-dev',baseline_code=30070)
 with zipfile.ZipFile(current) as orig,zipfile.ZipFile(target,'w',allowZip64=False) as out:
  for info in orig.infolist():out.writestr(copy.copy(info),updates.pop(info.filename,orig.read(info)))
  require(not updates,'Unexpected new assets')
 d=delta(entries(target));pathlib.Path('delta.json').write_text(json.dumps(d));check_payload(base,target,30086,d)
 print('PASS PSC 2.14 and exact label update; immutable V70 native baseline preserved')
if __name__=='__main__':
 base,current,target=map(pathlib.Path,sys.argv[1:4])
 if len(sys.argv)>4 and sys.argv[4]=='--review-local':
  folder=pathlib.Path(sys.argv[5]);build(base,current,target,{name:(folder/name).read_bytes() for name in FILES},True)
 else:
  with tempfile.TemporaryDirectory() as tmp:
   folder=pathlib.Path(tmp);git(folder,'init','-q');git(folder,'remote','add','origin','https://github.com/angsokhey11-cloud/big-brother-dashboard.git');git(folder,'fetch','-q','--depth=1','origin',SOURCE)
   require(git(folder,'rev-parse','FETCH_HEAD').decode().strip()==SOURCE,'Source revision mismatch')
   build(base,current,target,{name:git(folder,'show',SOURCE+':'+name) for name in FILES})
