"""V90: exact approved Stock-Flow expiry change, preserving V89 accounting and native assets."""
import copy,json,pathlib,re,subprocess,sys,tempfile,zipfile
from verify_v70_security_baseline import entries,sha,require,check_payload,patch_manifest
HERE=pathlib.Path(__file__).resolve().parent
SOURCE='e1fa352cc1ed1b915d3d2b27526feb0b076ffe0f'
V89_SHA='bc497e9cd8137267b51ca73b8ed928cfbe6d3c6ee809251069bcf75557e8ad42'
STOCK='assets/big-brother-stock-managemenet/'
DASH='assets/big-brother-dashboard/'
FILES=['stock-flow.js','index.html','mobile.html']
def build(base,current,target,src,review=False):
 require(sha(current.read_bytes())==V89_SHA,'Wrong published V89 package')
 old,recent=entries(base),entries(current)
 def delta(data):return {k:{'before':sha(old[k]) if k in old else None,'after':sha(v)} for k,v in data.items() if k!='AndroidManifest.xml' and old.get(k)!=v}
 check_payload(base,current,30089,delta(recent))
 updates={STOCK+'stock-flow.js':src['stock-flow.js']}
 v='20261230-damage-expiry1'
 for name in ('index.html','mobile.html'):
  k=STOCK+name
  prior=recent[k].decode()
  marker='stock-flow.js?v=20261228-accounting-fixes'
  require(prior.count(marker)==1 and ('stock-flow.js?v='+v) in src[name].decode(),'Unexpected stock loader')
  updates[k]=prior.replace(marker,'stock-flow.js?v='+v).encode()
 route=r'(big-brother-stock-managemenet/(?:mobile\.html\?embed=1|index\.html\?embed=1&view=keyin)&v=)[\w.-]+'
 for scope in ('','offline-test/'):
  prefix=DASH+scope;selected={}
  for name in ('mobile.js','mobile-main-menu-stockcontrol-v5.js','mobile-main-menu-v3.js','index.html','legacy-dashboard-v3.40.html'):
   k=prefix+name
   if k not in recent:continue
   data=re.sub(route,lambda m:m.group(1)+v,recent[k].decode()).encode()
   if data!=recent[k]:updates[k]=data;selected[name]=data
  require('mobile.js' in selected and 'mobile-main-menu-stockcontrol-v5.js' in selected,'Missing Stock-Flow route')
  cache='bbui-'+sha(b''.join(k.encode()+data for k,data in sorted(selected.items())))[:16]
  for name in ('mobile.html','sw.js','pwa-install.js'):
   k=prefix+name;s=recent[k].decode()
   for changed in ('mobile.js','mobile-main-menu-stockcontrol-v5.js','mobile-main-menu-v3.js','mobile-sales-support-home.js'):
    s=re.sub(r'('+re.escape(changed)+r'\?v=)[\w.-]+',lambda m:m.group(1)+cache,s)
   if name=='sw.js':
    pre='bb-mobile-preview-shell-' if scope else 'bb-mobile-shell-'
    s,n=re.subn(r"const CACHE='"+re.escape(pre)+r"[\w.-]+';", "const CACHE='"+pre+cache+"';",s);require(n==1,'Missing shell cache')
   if s.encode()!=recent[k]:updates[k]=s.encode()
 pins=[{'path':k,'before':sha(recent[k]),'after':sha(data)} for k,data in sorted(updates.items())]
 if review:(HERE/'damage-expiry-v90-pins.json').write_text(json.dumps(pins,indent=2)+'\n')
 else:require(pins==json.loads((HERE/'damage-expiry-v90-pins.json').read_text()),'Reviewed asset delta mismatch')
 updates['AndroidManifest.xml']=patch_manifest(old['AndroidManifest.xml'],30090,'3.0.90-bundled-dev',baseline_code=30070)
 with zipfile.ZipFile(current) as orig,zipfile.ZipFile(target,'w',allowZip64=False) as out:
  for info in orig.infolist():out.writestr(copy.copy(info),updates.pop(info.filename,orig.read(info)))
 require(not updates,'Unexpected new asset')
 d=delta(entries(target));pathlib.Path('delta.json').write_text(json.dumps(d));check_payload(base,target,30090,d)
 print('PASS exact Stock-Flow source, rotation of native routes/cache, and V70 immutable baseline')
def git(folder,*args):return subprocess.check_output(['git','-C',str(folder),*args])
if __name__=='__main__':
 base,current,target=map(pathlib.Path,sys.argv[1:4])
 if len(sys.argv)>4 and sys.argv[4]=='--review-local':
  folder=pathlib.Path(sys.argv[5]);build(base,current,target,{n:(folder/n).read_bytes() for n in FILES},True)
 else:
  with tempfile.TemporaryDirectory() as tmp:
   folder=pathlib.Path(tmp);git(folder,'init','-q');git(folder,'remote','add','origin','https://github.com/angsokhey11-cloud/big-brother-stock-managemenet.git');git(folder,'fetch','-q','--depth=1','origin',SOURCE)
   require(git(folder,'rev-parse','FETCH_HEAD').decode().strip()==SOURCE,'Wrong pinned source revision')
   build(base,current,target,{n:git(folder,'show',SOURCE+':'+n) for n in FILES})
