"""Build approved web-only delta on exact published V83, retaining V70 baseline."""
import copy,json,pathlib,sys,tempfile,zipfile
from verify_v70_security_baseline import entries,sha,require,check_payload,patch_manifest
from accounting_fixes_overlay import apply
base,current,target=map(pathlib.Path,sys.argv[1:4]); here=pathlib.Path(__file__).parent
pins=here/'accounting-fixes-pins.json';cfg=json.loads(pins.read_text())
require(sha(current.read_bytes())=='efb1c7dad8c27ee5f7f0c9b5650fdab39b6b7e883adce5a23ae2f0b113473277','Wrong V83 APK')
old,recent=entries(base),entries(current)
def delta(data):
 return {k:{'before':sha(old[k]) if k in old else None,'after':sha(v)} for k,v in data.items() if k!='AndroidManifest.xml' and old.get(k)!=v}
check_payload(base,current,30083,delta(recent))
updates={}
with tempfile.TemporaryDirectory() as t:
 assets=pathlib.Path(t)
 for x in cfg:
  rel=x['module']+'/'+x['path'];p=assets/rel;p.parent.mkdir(parents=True,exist_ok=True);p.write_bytes(recent['assets/'+rel])
 apply(assets,pins)
 for x in cfg:
  rel=x['module']+'/'+x['path'];payload=(assets/rel).read_bytes();require(sha(payload)==x['androidSHA'],'Unexpected overlay bytes '+rel);updates['assets/'+rel]=payload
require(set(updates)=={'assets/'+x['module']+'/'+x['path'] for x in cfg},'Unexpected delta')
updates['AndroidManifest.xml']=patch_manifest(old['AndroidManifest.xml'],30084,'3.0.84-bundled-dev',baseline_code=30070)
with zipfile.ZipFile(current) as orig,zipfile.ZipFile(target,'w',allowZip64=False) as out:
 for info in orig.infolist():out.writestr(copy.copy(info),updates.pop(info.filename,orig.read(info)))
require(not updates,'Unexpected new entry')
d=delta(entries(target));pathlib.Path('delta.json').write_text(json.dumps(d))
check_payload(base,target,30084,d)
