"""V103: preserve exact V102 APK with scoped Cash Shortage web-only delta."""
import copy,hashlib,json,sys,zipfile
from pathlib import Path
from verify_v70_security_baseline import entries,require,patch_manifest
from manifest_version_v100 import patch_manifest as patch_v100
from manifest_version_v101 import patch_manifest as patch_v101
from manifest_version_v102 import patch_manifest as patch_v102
from manifest_version_v103 import patch_manifest as patch_v103
from cash_shortage_overlay_v103 import patch_assets
base,approved,previous,output,report=map(Path,sys.argv[1:])
sha=lambda data:hashlib.sha256(data).hexdigest()
require(sha(base.read_bytes())=='ab364e58ce75d01b97693fd229c20d6637eda82948938b0bb277472b0ec3bb4c','Wrong V70 native baseline')
require(sha(previous.read_bytes())=='57bdf857f2d420839d90762d9d28b73ef72a0104290af35ec378a00b63a56776','Wrong published V102 baseline')
require(sha(approved.read_bytes())=='8be73e533b84618569bb1e565f93ad27cb1918f450ceb0d5df16cc8f71ed4515','Wrong published V95 bridge baseline')
original,bridge,before=entries(base),entries(approved),entries(previous)
require(bridge['AndroidManifest.xml']==patch_manifest(original['AndroidManifest.xml'],30095,'3.0.95-bundled-dev',baseline_code=30070),'Unexpected V95 manifest')
expected_v99=patch_manifest(original['AndroidManifest.xml'],30099,'3.0.99-bundled-dev',baseline_code=30070)
expected_v100=patch_v100(expected_v99,30100,'3.0.100-bundled-dev',baseline_code=30099)
expected_v101=patch_v101(expected_v100,30101,'3.0.101-bundled-dev',baseline_code=30100)
require(before['AndroidManifest.xml']==patch_v102(expected_v101,30102,'3.0.102-bundled-dev',baseline_code=30101),'Unexpected V102 manifest')
immutable=lambda n:not n.startswith('assets/') or n.startswith(('assets/big-brother-dashboard/security-vendor/','assets/dexopt/'))
require(set(original)<=set(before),'V70 entries missing')
require({n for n in original if immutable(n)}=={n for n in before if immutable(n)},'Native/security entry set changed')
# V95 included the explicitly reviewed V94 native file-output bridge. The ONLY
# permitted V70 native delta is its compiler DEX and corresponding ART profiles.
reviewed_bridge={'classes.dex','assets/dexopt/baseline.prof','assets/dexopt/baseline.profm'}
require({n for n in original if immutable(n)}=={n for n in bridge if immutable(n)},'V95 native entry set changed')
bridge_delta={n for n in original if immutable(n) and n!='AndroidManifest.xml' and bridge[n]!=original[n]}
require('classes.dex' in bridge_delta and bridge_delta<=reviewed_bridge,'Unexpected historical native bridge delta: '+str(bridge_delta))
require(all(before[n]==bridge[n] for n in bridge if immutable(n) and n!='AndroidManifest.xml'),'V102 native assets differ from the exact published V95 native bridge')
# Apply only explicitly reviewed changes to the exact released V102 assets. All anchors must match.
read=lambda rel:before['assets/'+rel].decode('utf-8')
patched=patch_assets(read)
updates={'assets/'+rel:text.encode('utf-8') for rel,text in patched.items()}
require(all(k in before and not immutable(k) for k in updates),'Non-web asset or new file in UI overlay')
require(all(b'https://angsokhey11-cloud.github.io/' not in updates[k] or b'https://angsokhey11-cloud.github.io/' in before[k] for k in updates),'Hosted UI origin introduced')
require(all(before[k]!=v for k,v in updates.items()),'Unexpected no-op asset')
updates['AndroidManifest.xml']=patch_v103(before['AndroidManifest.xml'],30103,'3.0.103-bundled-dev',baseline_code=30102)
with zipfile.ZipFile(previous) as src,zipfile.ZipFile(output,'w',allowZip64=False) as dst:
    for info in src.infolist():dst.writestr(copy.copy(info),updates.get(info.filename,src.read(info)))
after=entries(output)
require(set(after)==set(before),'APK file inventory changed')
require({n for n in after if after[n]!=before[n]}==set(updates),'Unreviewed APK delta')
require(all(after[n]==before[n] for n in before if n not in updates),'Unexpected native/web change')
# Preserve the cumulative immutable V70 vendor lock. V95 native bridge is the sole reviewed exception.
lock=json.loads(Path(__file__).with_name('security-vendor-lock.json').read_text())
vendor='assets/big-brother-dashboard/security-vendor/'
for name,pin in lock.items():
    require(sha(original[vendor+name])==pin['sha256']==sha(after[vendor+name]),'Security vendor digest mismatch: '+name)
    for url in pin.get('replaces',[pin['url']]+pin.get('aliases',[])):
        for n,data in after.items():
            if n.startswith('assets/') and not n.startswith(vendor) and n.endswith(('.html','.js','.mjs','.css')):
                require(url.encode() not in data,'Remote dependency restored: '+n)
cumulative={n:{'before':sha(original[n]) if n in original else None,'after':sha(after[n])} for n in after if n!='AndroidManifest.xml' and not immutable(n) and original.get(n)!=after[n]}
report.with_name('v70-cumulative-web-delta.json').write_text(json.dumps(cumulative,indent=2))
report.write_text(json.dumps({n:{'before':sha(before[n]),'after':sha(after[n])} for n in sorted(updates)},indent=2))
print('PASS V103 exact V102 web-only delta, V70 security + exact published V95 bridge, version-only manifest:',sorted(updates))
