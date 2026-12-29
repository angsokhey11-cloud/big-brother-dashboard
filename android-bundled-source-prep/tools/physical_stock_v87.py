"""Exact PSC 2.15 source + label-only patch on the published V86 native app."""
import copy,json,pathlib,subprocess,sys,tempfile,zipfile
from verify_v70_security_baseline import entries,sha,require,check_payload,patch_manifest
HERE=pathlib.Path(__file__).resolve().parent
SOURCE='bd6e664df1aeb6332bf17e61a17f079f5401d147'
V86_SHA='7cc0ec634db5651b03c79fd970b27fdb228dabfc6ea1a23b37baa8e7574c9c68'
PREFIX='assets/big-brother-dashboard/'
FILES=['physical-stock-control.html','physical-stock-control-v2.js','physical-stock-control-v2.css']
ROUTE_FILES=['legacy-dashboard-v3.40.html','mobile-main-menu-stockcontrol-v5.js','mobile-sales-support-home.js','mobile.js']
def git(folder,*args):
 return subprocess.check_output(['git','-C',str(folder),*args])
def build(base,current,target,src,review=False):
 require(sha(current.read_bytes())==V86_SHA,'Wrong signed V86 package')
 old,recent=entries(base),entries(current)
 def delta(data):return {k:{'before':sha(old[k]) if k in old else None,'after':sha(v)} for k,v in data.items() if k!='AndroidManifest.xml' and old.get(k)!=v}
 check_payload(base,current,30086,delta(recent))
 updates={};pins=[]
 for name in FILES:
  key=PREFIX+name
  data=src[name].replace(b'https://angsokhey11-cloud.github.io',b'https://app.bigbrother.test').replace(b'//angsokhey11-cloud.github.io',b'//app.bigbrother.test')
  updates[key]=data;pins.append({'path':key,'before':sha(recent[key]),'source':sha(src[name]),'after':sha(data)})
 for key in [PREFIX+x for x in ROUTE_FILES]:
  before=recent[key]
  require(before.count(b'physical-stock-control.html?embed=1&v=2.11')==1,'Missing exact physical stock route '+key)
  data=before.replace(b'physical-stock-control.html?embed=1&v=2.11',b'physical-stock-control.html?embed=1&v=2.15')
  updates[key]=data;pins.append({'path':key,'before':sha(before),'after':sha(data)})
 for key,data in recent.items():
  if key.startswith('assets/') and key.endswith(('.js','.html','.json')):
   require(b'Pending Borrowed Stock' not in data,'Stale stock loan label '+key)
 if review:(HERE/'physical-stock-v87-pins.json').write_text(json.dumps(pins,indent=2)+'\n')
 else:require(pins==json.loads((HERE/'physical-stock-v87-pins.json').read_text()),'Reviewed source hash mismatch')
 updates['AndroidManifest.xml']=patch_manifest(old['AndroidManifest.xml'],30087,'3.0.87-bundled-dev',baseline_code=30070)
 with zipfile.ZipFile(current) as orig,zipfile.ZipFile(target,'w',allowZip64=False) as out:
  for info in orig.infolist():out.writestr(copy.copy(info),updates.pop(info.filename,orig.read(info)))
  require(not updates,'Unexpected new assets')
 d=delta(entries(target));pathlib.Path('delta.json').write_text(json.dumps(d));check_payload(base,target,30087,d)
 print('PASS PSC 2.15 and calendar, verification and route update; immutable V70 native baseline preserved')
if __name__=='__main__':
 base,current,target=map(pathlib.Path,sys.argv[1:4])
 if len(sys.argv)>4 and sys.argv[4]=='--review-local':
  folder=pathlib.Path(sys.argv[5]);build(base,current,target,{name:(folder/name).read_bytes() for name in FILES},True)
 else:
  with tempfile.TemporaryDirectory() as tmp:
   folder=pathlib.Path(tmp);git(folder,'init','-q');git(folder,'remote','add','origin','https://github.com/angsokhey11-cloud/big-brother-dashboard.git');git(folder,'fetch','-q','--depth=1','origin',SOURCE)
   require(git(folder,'rev-parse','FETCH_HEAD').decode().strip()==SOURCE,'Source revision mismatch')
   build(base,current,target,{name:git(folder,'show',SOURCE+':'+name) for name in FILES})
