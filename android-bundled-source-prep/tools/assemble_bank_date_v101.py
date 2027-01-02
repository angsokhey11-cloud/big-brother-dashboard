"""V101: preserve V100 APK, replace the exact reviewed Bank Register web asset, and update version only."""
import copy,hashlib,json,sys,zipfile
from pathlib import Path
from verify_v70_security_baseline import entries,require,patch_manifest
from manifest_version_v100 import patch_manifest as patch_v100
from manifest_version_v101 import patch_manifest as patch_v101
base,approved,previous,source,output=map(Path,sys.argv[1:])
sha=lambda data:hashlib.sha256(data).hexdigest()
require(sha(base.read_bytes())=='ab364e58ce75d01b97693fd229c20d6637eda82948938b0bb277472b0ec3bb4c','Wrong V70 native baseline')
require(sha(previous.read_bytes())=='f2533763689fdd901137e02b5086d39d1f96db34d2440a8bd62ef496a92b0631','Wrong published V100 baseline')
require(sha(approved.read_bytes())=='8be73e533b84618569bb1e565f93ad27cb1918f450ceb0d5df16cc8f71ed4515','Wrong published V95 bridge baseline')
original,bridge,before=entries(base),entries(approved),entries(previous)
require(bridge['AndroidManifest.xml']==patch_manifest(original['AndroidManifest.xml'],30095,'3.0.95-bundled-dev',baseline_code=30070),'Unexpected V95 manifest')
expected_v99=patch_manifest(original['AndroidManifest.xml'],30099,'3.0.99-bundled-dev',baseline_code=30070)
require(before['AndroidManifest.xml']==patch_v100(expected_v99,30100,'3.0.100-bundled-dev',baseline_code=30099),'Unexpected V100 manifest')
immutable=lambda n:not n.startswith('assets/') or n.startswith(('assets/big-brother-dashboard/security-vendor/','assets/dexopt/'))
require(set(original)<=set(before),'V70 entries missing')
require({n for n in original if immutable(n)}=={n for n in before if immutable(n)},'Native/security entry set changed')
# V95 included the explicitly reviewed V94 native file-output bridge. The ONLY
# permitted V70 native delta is its compiler DEX and corresponding ART profiles.
reviewed_bridge={'classes.dex','assets/dexopt/baseline.prof','assets/dexopt/baseline.profm'}
require({n for n in original if immutable(n)}=={n for n in bridge if immutable(n)},'V95 native entry set changed')
bridge_delta={n for n in original if immutable(n) and n!='AndroidManifest.xml' and bridge[n]!=original[n]}
require('classes.dex' in bridge_delta and bridge_delta<=reviewed_bridge,'Unexpected historical native bridge delta: '+str(bridge_delta))
require(all(before[n]==bridge[n] for n in bridge if immutable(n) and n!='AndroidManifest.xml'),'V100 native assets differ from the exact published V95 native bridge')
path='assets/big-brother-admin-work/bank-register.html'
require(path in before,'Bank Register missing from approved V100')
require(sha(before[path])=='09e5f0182e3bfc41c5a8348b669a0e1be9fe2ebdfc8a63e105b56420bd82c706','Unexpected V100 bank register; review exact source before updating')
data=source.read_bytes()
require(sha(data)=='9c05a07a6e1e61ca6ec2335c5114b9db9b1d4d67f675eaa785071ba4352024a9','PWA source hash mismatch')
data=data.replace(b'https://angsokhey11-cloud.github.io/',b'https://app.bigbrother.test/')
require(sha(data)=='0b8888a3d7e9e62807ad56932f03d2f4218d4ce79a07216fc143267122c47967','Native URL rewrite hash mismatch')
require(b'https://angsokhey11-cloud.github.io/' not in data,'Hosted UI restored')
require(b'currentYear-1' in data and b'Explicit years must never be silently rolled back' in data,'Date guard absent')
updates={path:data,'AndroidManifest.xml':patch_v101(before['AndroidManifest.xml'],30101,'3.0.101-bundled-dev',baseline_code=30100)}
with zipfile.ZipFile(previous) as src,zipfile.ZipFile(output,'w',allowZip64=False) as dst:
    for info in src.infolist():dst.writestr(copy.copy(info),updates.get(info.filename,src.read(info)))
after=entries(output)
require(set(after)==set(before),'APK file inventory changed')
require({n for n in after if after[n]!=before[n]}==set(updates),'Unreviewed APK delta')
require(all(after[n]==before[n] for n in before if n not in updates),'Unexpected web/native change')
print('PASS V101 exact V100 web-only delta, V70 security + exact published V95 native file-output bridge, version-only manifest:',sorted(updates))
