"""V102: preserve exact V101 APK with scoped Stock Adjustment web-only delta."""
import copy,hashlib,json,sys,zipfile
from pathlib import Path
from verify_v70_security_baseline import entries,require,patch_manifest
from manifest_version_v100 import patch_manifest as patch_v100
from manifest_version_v101 import patch_manifest as patch_v101
from manifest_version_v102 import patch_manifest as patch_v102
from stock_adjustment_ui_overlay_v102 import patch_assets
base,approved,previous,output,report=map(Path,sys.argv[1:])
sha=lambda data:hashlib.sha256(data).hexdigest()
require(sha(base.read_bytes())=='ab364e58ce75d01b97693fd229c20d6637eda82948938b0bb277472b0ec3bb4c','Wrong V70 native baseline')
require(sha(previous.read_bytes())=='c26ef1a8c71bcb7eae25a58edd584be8391fc1774dcbf8e8b224083d28116ec7','Wrong published V101 baseline')
require(sha(approved.read_bytes())=='8be73e533b84618569bb1e565f93ad27cb1918f450ceb0d5df16cc8f71ed4515','Wrong published V95 bridge baseline')
original,bridge,before=entries(base),entries(approved),entries(previous)
require(bridge['AndroidManifest.xml']==patch_manifest(original['AndroidManifest.xml'],30095,'3.0.95-bundled-dev',baseline_code=30070),'Unexpected V95 manifest')
expected_v99=patch_manifest(original['AndroidManifest.xml'],30099,'3.0.99-bundled-dev',baseline_code=30070)
expected_v100=patch_v100(expected_v99,30100,'3.0.100-bundled-dev',baseline_code=30099)
require(before['AndroidManifest.xml']==patch_v101(expected_v100,30101,'3.0.101-bundled-dev',baseline_code=30100),'Unexpected V101 manifest')
immutable=lambda n:not n.startswith('assets/') or n.startswith(('assets/big-brother-dashboard/security-vendor/','assets/dexopt/'))
require(set(original)<=set(before),'V70 entries missing')
require({n for n in original if immutable(n)}=={n for n in before if immutable(n)},'Native/security entry set changed')
# V95 included the explicitly reviewed V94 native file-output bridge. The ONLY
# permitted V70 native delta is its compiler DEX and corresponding ART profiles.
reviewed_bridge={'classes.dex','assets/dexopt/baseline.prof','assets/dexopt/baseline.profm'}
require({n for n in original if immutable(n)}=={n for n in bridge if immutable(n)},'V95 native entry set changed')
bridge_delta={n for n in original if immutable(n) and n!='AndroidManifest.xml' and bridge[n]!=original[n]}
require('classes.dex' in bridge_delta and bridge_delta<=reviewed_bridge,'Unexpected historical native bridge delta: '+str(bridge_delta))
require(all(before[n]==bridge[n] for n in bridge if immutable(n) and n!='AndroidManifest.xml'),'V101 native assets differ from the exact published V95 native bridge')
# The patcher is identical to the reviewed Windows scoped overlay. All anchors must match.
read=lambda rel:before['assets/'+rel].decode('utf-8').replace('\r\n','\n')
patched=patch_assets(read)
updates={'assets/'+rel:text.encode('utf-8') for rel,text in patched.items()}
require(all(k in before and not immutable(k) for k in updates),'Non-web asset or new file in UI overlay')
require(all(b'https://angsokhey11-cloud.github.io/' not in updates[k] or b'https://angsokhey11-cloud.github.io/' in before[k] for k in updates),'Hosted UI origin introduced')
require(all(before[k]!=v for k,v in updates.items()),'Unexpected no-op asset')
updates['AndroidManifest.xml']=patch_v102(before['AndroidManifest.xml'],30102,'3.0.102-bundled-dev',baseline_code=30101)
with zipfile.ZipFile(previous) as src,zipfile.ZipFile(output,'w',allowZip64=False) as dst:
    for info in src.infolist():dst.writestr(copy.copy(info),updates.get(info.filename,src.read(info)))
after=entries(output)
require(set(after)==set(before),'APK file inventory changed')
require({n for n in after if after[n]!=before[n]}==set(updates),'Unreviewed APK delta')
require(all(after[n]==before[n] for n in before if n not in updates),'Unexpected native/web change')
report.write_text(json.dumps({n:{'before':sha(before[n]),'after':sha(after[n])} for n in sorted(updates)},indent=2))
print('PASS V102 exact V101 web-only delta, V70 security + exact published V95 bridge, version-only manifest:',sorted(updates))
