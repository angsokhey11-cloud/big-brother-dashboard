"""Apply only reviewed batch-wallet changes to the signed V80 payload."""
import sys,json,pathlib,copy,zipfile,subprocess,re,difflib,tempfile
from verify_v70_security_baseline import entries,sha,require,check_payload,patch_manifest
base,current,target=map(pathlib.Path,sys.argv[1:])
here=pathlib.Path(__file__).parent
pins=json.loads((here/'batch-wallet-v81-pins.json').read_text())
require(sha(current.read_bytes())=='2cfa3146de87ed3470cb43ac51b01686f361e60edc7a2526877ccf45c34d85f1','Wrong V80 APK')
old=entries(base); recent=entries(current)
allowed=set(json.loads((here/'stock-v72-pins.json').read_text()))
for pin in ['cash-v73-pins.json','cash-v76-pins.json','cash-v77-pins.json','smart-v78-pins.json','batch-wallet-v79-pins.json','batch-wallet-v80-pins.json']:
    allowed.update('assets/'+p for p in json.loads((here/pin).read_text()))
delta={k:{'before':sha(old[k]) if k in old else None,'after':sha(v)} for k,v in recent.items() if k!='AndroidManifest.xml' and old.get(k)!=v}
require(set(delta)<=allowed,'Unexpected V80 changes')
check_payload(base,current,30080,delta)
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
    if file.endswith('.html') and repo in ('big-brother-ar','big-brother-customers-editor'):
        oldline=[l for l in installed.splitlines() if 'bb_wallet_' in l]
        newlines=[l for l in after.splitlines() if 'bb_smart_ar' in l or 'bb_wallet_admin' in l]
        require(len(oldline)==len(newlines)==1,'Loader drift '+path)
        data=installed.replace(oldline[0],newlines[0])
        data=re.sub(r'ar-multi-outlet-batch-bank-v1.js\?v=[\w-]+','ar-multi-outlet-batch-bank-v1.js?v=smart1',data)
    elif file=='ar-multi-outlet-batch-bank-v1.js':
        data=native(after)
    elif file in ('bank-history.html','bank-register.html','bank-transaction-bulk-review.html'):
        data=native(after)
        if 'https://telegram.org/js/telegram-web-app.js' not in installed:
            data=data.replace('<script src="https://telegram.org/js/telegram-web-app.js"></script>','')
        require('https://angsokhey11-cloud.github.io/' not in data,'Remote module link')
    elif installed==native(before):
        data=native(after)
    else:
        data=apply_changes(before,after,installed,path)
    require(data!=installed,'No applied update '+path)
    if file.endswith('.js'):
        subprocess.run(['node','--check'],input=data,text=True,check=True)
    else:
        for script in re.findall(r'<script[^>]*>(.*?)</script>',data,re.S|re.I):
            if script.strip():subprocess.run(['node','--check'],input=script,text=True,check=True)
    payload=data.encode()
    updates[key]=payload
    delta[key]={'before':sha(old[key]) if key in old else None,'after':sha(payload)}
    print('Verified batch wallet update',path,sha(payload))
pathlib.Path('delta.json').write_text(json.dumps(delta))
updates['AndroidManifest.xml']=patch_manifest(old['AndroidManifest.xml'],30081,'3.0.81-bundled-dev',baseline_code=30070)
with zipfile.ZipFile(current) as orig,zipfile.ZipFile(target,'w',allowZip64=False) as out:
    for info in orig.infolist():out.writestr(copy.copy(info),updates.pop(info.filename,orig.read(info)))
    for name,data in updates.items():out.writestr(name,data,compress_type=zipfile.ZIP_DEFLATED)
check_payload(base,target,30081,delta)
