"""Invalidate only V87's stale bundled mobile menu shell cache, preserving all business and native assets."""
import copy,json,pathlib,re,sys,zipfile
from verify_v70_security_baseline import entries,sha,require,check_payload,patch_manifest
HERE=pathlib.Path(__file__).resolve().parent
V87_SHA='8e7cb028e9bb15e185a0f2bccda27da5e53fb283b0bdc913f9b759da97f947b5'
PREFIX='assets/big-brother-dashboard/'
VERSION='20261229-loan88'
MENU=r'(mobile(?:-main-menu-(?:stockcontrol-v5|v3)|-sales-support-home)?\.js|pwa-install\.js)\?v=[\w.-]+'
SHELLS=('', 'offline-test/')
def build(base,current,target,review=False):
 require(sha(current.read_bytes())==V87_SHA,'Wrong signed V87 package')
 old,recent=entries(base),entries(current)
 def delta(data):return {k:{'before':sha(old[k]) if k in old else None,'after':sha(v)} for k,v in data.items() if k!='AndroidManifest.xml' and old.get(k)!=v}
 check_payload(base,current,30087,delta(recent))
 updates={};pins=[]
 for shell in SHELLS:
  for name in ('mobile.html','sw.js','pwa-install.js'):
   key=PREFIX+shell+name;before=recent[key];text=before.decode()
   text,n=re.subn(MENU,lambda m:m.group(1)+'?v='+VERSION,text)
   require(n>0,'Missing stale version references '+key)
   if name=='sw.js':
    old_cache='bb-mobile-preview-shell-v101' if shell else 'bb-mobile-shell-security-review-63'
    new_cache='bb-mobile-preview-shell-v88-loan' if shell else 'bb-mobile-shell-v88-loan'
    require(text.count("const CACHE='"+old_cache+"';")==1,'Incorrect old cache name '+key)
    text=text.replace("const CACHE='"+old_cache+"';","const CACHE='"+new_cache+"';")
   data=text.encode();updates[key]=data;pins.append({'path':key,'before':sha(before),'after':sha(data)})
  for name in ('mobile.js','mobile-main-menu-stockcontrol-v5.js','mobile-main-menu-v3.js','mobile-sales-support-home.js'):
   key=PREFIX+shell+name;before=recent[key];text=before.decode()
   require('Outstanding Stock Loan' in text and 'Pending Borrowed Stock' not in text,'Incorrect stock loan label '+key)
   text,n=re.subn(r'(pending-borrowed-stock\.html\?embed=1&mobile=1&v=)[\w.-]+',lambda m:m.group(1)+VERSION,text)
   require(n==1,'Missing exact stock loan route '+key)
   data=text.encode();updates[key]=data;pins.append({'path':key,'before':sha(before),'after':sha(data)})
 if review:(HERE/'menu-cache-v88-pins.json').write_text(json.dumps(pins,indent=2)+'\n')
 else:require(pins==json.loads((HERE/'menu-cache-v88-pins.json').read_text()),'Reviewed overlay hash mismatch')
 updates['AndroidManifest.xml']=patch_manifest(old['AndroidManifest.xml'],30088,'3.0.88-bundled-dev',baseline_code=30070)
 with zipfile.ZipFile(current) as orig,zipfile.ZipFile(target,'w',allowZip64=False) as out:
  for info in orig.infolist():out.writestr(copy.copy(info),updates.pop(info.filename,orig.read(info)))
 require(not updates,'Unexpected new assets')
 d=delta(entries(target));pathlib.Path('delta.json').write_text(json.dumps(d));check_payload(base,target,30088,d)
 print('PASS V88 narrow UI cache rotation and immutable V70 native baseline')
if __name__=='__main__':
 base,current,target=map(pathlib.Path,sys.argv[1:4]);build(base,current,target,'--review-local' in sys.argv)
