"""Build the approved web-only Inventory V2 delta on exact published V82."""
import copy,json,pathlib,subprocess,sys,tempfile,zipfile
from verify_v70_security_baseline import entries,sha,require,check_payload,patch_manifest
from inventory_v2_overlay import apply
base,current,target=map(pathlib.Path,sys.argv[1:4])
tests=pathlib.Path(sys.argv[4]).resolve()
here=pathlib.Path(__file__).resolve().parent
manifest=here/'inventory-v2-overlay.json'
require(sha(current.read_bytes())=='2d96cfaeceb7ebf408a782f5c50133ce94a99135068e530f08b7e954f71f0039','Wrong V82 APK')
old=entries(base);recent=entries(current)
allowed=set(json.loads((here/'stock-v72-pins.json').read_text()))
for pin in ['cash-v73-pins.json','cash-v76-pins.json','cash-v77-pins.json','smart-v78-pins.json','batch-wallet-v79-pins.json','batch-wallet-v80-pins.json','batch-wallet-v81-pins.json','batch-wallet-v82-pins.json']:
    allowed.update('assets/'+p for p in json.loads((here/pin).read_text()))
delta={k:{'before':sha(old[k]) if k in old else None,'after':sha(v)} for k,v in recent.items() if k!='AndroidManifest.xml' and old.get(k)!=v}
require(set(delta)<=allowed,'Unexpected V82 changes')
check_payload(base,current,30082,delta)
cfg=json.loads(manifest.read_text());updates={}
with tempfile.TemporaryDirectory(prefix='bb-v83-') as temp:
    assets=pathlib.Path(temp)
    for item in cfg['files']:
        rel=item['repository']+'/'+item['path'];key='assets/'+rel
        if key in recent:
            p=assets/rel;p.parent.mkdir(parents=True,exist_ok=True);p.write_bytes(recent[key])
    apply(assets,'Android',manifest)
    for script,args in [('stock-browser.py',[assets/'big-brother-stock-managemenet']),('browser-smoke.py',[assets]),('count-browser.py',[assets/'big-brother-stock-managemenet'])]:
        subprocess.run([sys.executable,str(tests/script),*map(str,args)],check=True)
    subprocess.run(['node',str(tests/'count-income-ui.mjs'),str(assets)],check=True)
    for item in cfg['files']:
        rel=item['repository']+'/'+item['path'];key='assets/'+rel
        payload=(assets/rel).read_bytes()
        require(payload!=recent.get(key),'Unchanged candidate asset '+key)
        updates[key]=payload
        if old.get(key)==payload:delta.pop(key,None)
        else:delta[key]={'before':sha(old[key]) if key in old else None,'after':sha(payload)}
require(len(updates)==44,'Expected 44 shared assets')
pathlib.Path('delta.json').write_text(json.dumps(delta))
updates['AndroidManifest.xml']=patch_manifest(old['AndroidManifest.xml'],30083,'3.0.83-bundled-dev',baseline_code=30070)
with zipfile.ZipFile(current) as orig,zipfile.ZipFile(target,'w',allowZip64=False) as out:
    for info in orig.infolist():out.writestr(copy.copy(info),updates.pop(info.filename,orig.read(info)))
    for name,data in updates.items():out.writestr(name,data,compress_type=zipfile.ZIP_DEFLATED)
check_payload(base,target,30083,delta)
