"""Apply only reviewed smart-search changes to the signed V77 payload."""
import sys,json,pathlib,copy,zipfile,subprocess,re,difflib
from verify_v70_security_baseline import entries,sha,require,check_payload,patch_manifest
base,current,target=map(pathlib.Path,sys.argv[1:])
here=pathlib.Path(__file__).parent
pins=json.loads((here/'smart-v78-pins.json').read_text())
require(sha(current.read_bytes())=='1986a1ec056c6ee097036fbd56424d0d64c9b18602b4ad5bfba10fe6ffc72310','Wrong V77 APK')
old=entries(base); recent=entries(current)
allowed=set(json.loads((here/'stock-v72-pins.json').read_text()))
for pin in ['cash-v73-pins.json','cash-v76-pins.json','cash-v77-pins.json']:
    allowed.update('assets/'+p for p in json.loads((here/pin).read_text()))
delta={k:{'before':sha(old[k]) if k in old else None,'after':sha(v)} for k,v in recent.items() if k!='AndroidManifest.xml' and old.get(k)!=v}
require(set(delta)<=allowed,'Unexpected V77 changes')
check_payload(base,current,30077,delta)
def native(data):
    return data.replace('https://angsokhey11-cloud.github.io/','https://app.bigbrother.test/')
def apply_changes(before,after,installed,path):
    a=native(before).splitlines(keepends=True); b=native(after).splitlines(keepends=True)
    data=installed
    for op,i,j,k,l in reversed(difflib.SequenceMatcher(None,a,b,autojunk=False).get_opcodes()):
        if op=='equal':continue
        # Include one unchanged line on each side so insertions target exact
        # functions rather than an ambiguous whitespace sequence.
        lo=max(0,i-1); hi=min(len(a),j+1)
        src=''.join(a[lo:hi]); dst=''.join(a[lo:i]+b[k:l]+a[j:hi])
        require(data.count(src)==1,'Native source context drift: '+path+' line '+str(i+1))
        data=data.replace(src,dst,1)
    return data
updates={}
for path,pin in pins.items():
    repo,file=path.split('/',1)
    key='assets/'+path
    require(key in recent,'Missing bundled asset '+key)
    before=subprocess.check_output(['git','-C','before/'+repo,'show',pin['before']+':'+file]).decode()
    after=subprocess.check_output(['git','-C','after/'+repo,'show',pin['after']+':'+file]).decode()
    require(before!=after,'Unchanged source '+path)
    installed=recent[key].decode()
    if installed==native(before):
        data=native(after)
    else:
        data=apply_changes(before,after,installed,path)
    require(data!=installed,'No applied update '+path)
    if path.endswith('.html'):
        for script in re.findall(r'<script[^>]*>(.*?)</script>',data,re.S|re.I):
            if script.strip():subprocess.run(['node','--check'],input=script,text=True,check=True)
    if 'function bbSmartRows(' in data:
        first=data.index('function bbCustomerSearchText(')
        last=data.index('\n  }',data.index('function bbSmartRows('))+4
        engine=data[first:last]
        subprocess.run(['node','-'],input=engine+"""
const assert=require('node:assert/strict');
const rows=[{name:'បង ណាក់',customerId:'CUS-123'},{name:'Dairy Market',customerId:'CUS-124'}];
assert.equal(bbSmartRows(rows,'បងណាក់',x=>x)[0].customerId,'CUS-123');
assert.equal(bbSmartRows(rows,'Dairy Makret',x=>x)[0].customerId,'CUS-124');
assert.equal(bbSmartRows(rows,'CUS125',x=>x).length,0);
""",text=True,check=True)
    payload=data.encode()
    updates[key]=payload
    delta[key]={'before':sha(old[key]) if key in old else None,'after':sha(payload)}
    print('Verified search update',path,sha(payload))
pathlib.Path('delta.json').write_text(json.dumps(delta))
updates['AndroidManifest.xml']=patch_manifest(old['AndroidManifest.xml'],30078,'3.0.78-bundled-dev',baseline_code=30070)
with zipfile.ZipFile(current) as orig,zipfile.ZipFile(target,'w',allowZip64=False) as out:
    for info in orig.infolist():out.writestr(copy.copy(info),updates.pop(info.filename,orig.read(info)))
    for name,data in updates.items():out.writestr(name,data,compress_type=zipfile.ZIP_DEFLATED)
check_payload(base,target,30078,delta)
