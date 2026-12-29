"""V89: apply only reviewed shared customer search/cache blocks, retaining every other native feature.
Static UI route/cache identifiers are derived from the actual updated asset bytes."""
import copy,json,pathlib,re,subprocess,sys,tempfile,zipfile
from verify_v70_security_baseline import entries,sha,require,check_payload,patch_manifest
HERE=pathlib.Path(__file__).resolve().parent
SOURCE='d682ca32834c967c44f0733baebcff278f27758a'
V88_SHA='f35b9790c515cf3549baf6ceaee70461e5e19ecb77e1a3b2730676735772e46e'
INV='assets/big-brother-invoice-generator/'
DASH='assets/big-brother-dashboard/'
FILES=['supabase-adapter.js','desktop-source-v20260924-invoiceseq1.html','invoice-quick-actions-admin-v1.js','index.html','mobile.html']
def once(s,a,b):
 require(s.count(a)==1,'Unexpected source marker '+a[:100]);return s.replace(a,b,1)
def block(s,a,b):
 i=s.index(a);return s[i:s.index(b,i)]
def stem(data):return 'bbui-'+sha(data)[:16]
def version_refs(s,pattern,version):
 return re.sub(pattern,lambda m:m.group(1)+version,s)
def refresh_static_dashboard(recent,updates,route_version):
 """Version actual changed route scripts + static shell, without rewriting worker logic."""
 patterns=r'(big-brother-invoice-generator/(?:mobile|index)\.html\?embed=1&v=)[\w.-]+'
 for scope in ('','offline-test/'):
  prefix=DASH+scope
  selected={}
  for name in ('mobile.js','mobile-main-menu-stockcontrol-v5.js','mobile-main-menu-v3.js','mobile-sales-support-home.js','index.html','legacy-dashboard-v3.40.html'):
   key=prefix+name
   if key not in recent:continue
   before=recent[key].decode()
   data=version_refs(before,patterns,route_version).encode()
   if recent[key]!=data:updates[key]=data;selected[name]=data
  require('mobile.js' in selected and 'mobile-main-menu-stockcontrol-v5.js' in selected,'Missing bundled Invoice routes')
  # Fingerprint new route scripts; rotate only the existing public shell cache namespace.
  v=stem(b''.join(k.encode()+v for k,v in sorted(selected.items())))
  for name in ('mobile.html','sw.js','pwa-install.js'):
   key=prefix+name;s=recent[key].decode()
   for changed in selected:
    if changed.endswith('.js'):
     s=version_refs(s,r'('+re.escape(changed)+r'\?v=)[\w.-]+',v)
   if name=='sw.js':
    cache='bb-mobile-preview-shell-' if scope else 'bb-mobile-shell-'
    s,n=re.subn(r"const CACHE='"+re.escape(cache)+r"[\w.-]+';", "const CACHE='"+cache+v+"';",s)
    require(n==1,'Missing static cache declaration')
   data=s.encode()
   if data!=recent[key]:updates[key]=data
def build(base,current,target,src,review=False):
 require(sha(current.read_bytes())==V88_SHA,'Wrong signed V88 package')
 old,recent=entries(base),entries(current)
 def delta(data):return {k:{'before':sha(old[k]) if k in old else None,'after':sha(v)} for k,v in data.items() if k!='AndroidManifest.xml' and old.get(k)!=v}
 check_payload(base,current,30088,delta(recent))
 updates={};web=src['supabase-adapter.js'].decode();key=INV+'supabase-adapter.js';s=recent[key].decode()
 s=once(s,'  let bbCustomerSearchTimer = 0;','  let bbOtherSearchQuery = \'\';\n  let bbOtherSearchStatus = \'\';\n  let bbAuthorizedLocations = new Set();')
 auth=block(web,'        bbAuthorizedLocations = new Set((data.locations','        if (!applyInvoiceBootstrapFast(data))')
 s=once(s,'        if (!applyInvoiceBootstrapFast(data))',auth+'        if (!applyInvoiceBootstrapFast(data))')
 s=once(s,block(s,'  function bbCustomerMatchesQuery(', '  /* Manual-only customer pricing'),block(web,'  function bbCustomerSearchText(', '  /* Manual-only customer pricing'))
 s=once(s,block(s,'  let bbActiveCustomerOption = -1;','  /* Prevent a stale Google-era Batch cache'),block(web,'  let bbActiveCustomerOption = -1;','  /* Prevent a stale Google-era Batch cache'))
 require('bbCustomerSearchTimer' not in s and 'bb_sales_search_other_location_customers_v2' in s,'Old auto search survived')
 updates[key]=s.encode()
 for name in ('desktop-source-v20260924-invoiceseq1.html','invoice-quick-actions-admin-v1.js'):
  key=INV+name;s=recent[key].decode()
  line='   window.bbInvalidateCustomerList?.(locationCode);'
  require(line in src[name].decode(),'Missing shared quick-create invalidation')
  updates[key]=once(s,'   const c=res.customer;bankLoaded=false;','   const c=res.customer;bankLoaded=false;\n'+line).encode()
 # The Windows/web source is authoritative for these blocks only; don't overwrite the
 # Android-native image/share bridge, payment flow, other reviewed overlays or endpoints.
 v=stem(b''.join(k.encode()+v for k,v in sorted(updates.items())))
 for name in ('index.html','mobile.html'):
  key=INV+name;s=recent[key].decode()
  for file in ('supabase-adapter.js','desktop-source-v20260924-invoiceseq1.html'):
   pattern=r'('+re.escape(file)+r'\?v=)[\w.-]+'
   s,n=re.subn(pattern,lambda m:m.group(1)+v,s);require(n==1,'Missing invoice loader '+key)
  updates[key]=s.encode()
 refresh_static_dashboard(recent,updates,v)
 pins=[{'path':k,'before':sha(recent[k]),'after':sha(v)} for k,v in sorted(updates.items())]
 if review:(HERE/'customer-cache-v89-pins.json').write_text(json.dumps(pins,indent=2)+'\n')
 else:require(pins==json.loads((HERE/'customer-cache-v89-pins.json').read_text()),'Reviewed overlay hash mismatch')
 updates['AndroidManifest.xml']=patch_manifest(old['AndroidManifest.xml'],30089,'3.0.89-bundled-dev',baseline_code=30070)
 with zipfile.ZipFile(current) as orig,zipfile.ZipFile(target,'w',allowZip64=False) as out:
  for info in orig.infolist():out.writestr(copy.copy(info),updates.pop(info.filename,orig.read(info)))
 require(not updates,'Unexpected new asset paths')
 d=delta(entries(target));pathlib.Path('delta.json').write_text(json.dumps(d));check_payload(base,target,30089,d)
 print('PASS shared invoice cache and search blocks, scoped static UI fingerprint, preserved V70 native baseline')
def git(folder,*args):return subprocess.check_output(['git','-C',str(folder),*args])
if __name__=='__main__':
 base,current,target=map(pathlib.Path,sys.argv[1:4])
 if len(sys.argv)>4 and sys.argv[4]=='--review-local':
  folder=pathlib.Path(sys.argv[5]);build(base,current,target,{name:(folder/name).read_bytes() for name in FILES},True)
 else:
  with tempfile.TemporaryDirectory() as tmp:
   folder=pathlib.Path(tmp);git(folder,'init','-q');git(folder,'remote','add','origin','https://github.com/angsokhey11-cloud/big-brother-invoice-generator.git');git(folder,'fetch','-q','--depth=1','origin',SOURCE)
   require(git(folder,'rev-parse','FETCH_HEAD').decode().strip()==SOURCE,'Shared source revision mismatch')
   build(base,current,target,{name:git(folder,'show',SOURCE+':'+name) for name in FILES})
