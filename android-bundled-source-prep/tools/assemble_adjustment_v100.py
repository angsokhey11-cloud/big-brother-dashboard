"""V100: only reviewed Stock Adjustment permission and navigation assets, V99 security identity."""
import copy,hashlib,sys,zipfile
from pathlib import Path
from verify_v70_security_baseline import entries,require,patch_manifest
from stock_adjustment_menu_v100 import patch_assets
from manifest_version_v100 import patch_manifest as patch_v100
base,previous,output=map(Path,sys.argv[1:])
require(hashlib.sha256(previous.read_bytes()).hexdigest()=='b6010a47b85d42db2ab214248f40d67c615779f456d472f3c6ba48e2379c876a','Wrong V99 baseline')
original,before=entries(base),entries(previous)
require(before['AndroidManifest.xml']==patch_manifest(original['AndroidManifest.xml'],30099,'3.0.99-bundled-dev',baseline_code=30070),'Unexpected V99 manifest')
updates={'assets/'+k:v.encode('utf-8') for k,v in patch_assets(lambda rel:before['assets/'+rel].decode('utf-8')).items()}
updates['AndroidManifest.xml']=patch_v100(before['AndroidManifest.xml'],30100,'3.0.100-bundled-dev',baseline_code=30099)
with zipfile.ZipFile(previous) as src,zipfile.ZipFile(output,'w',allowZip64=False) as dst:
    for info in src.infolist():dst.writestr(copy.copy(info),updates.get(info.filename,src.read(info)))
after=entries(output)
require(set(after)==set(before),'APK file inventory changed')
require({n for n in after if after[n]!=before[n]}==set(updates),'Unreviewed APK delta')
require(all(n=='AndroidManifest.xml' or n.startswith('assets/big-brother-dashboard/') for n in updates),'Unexpected scope')
print('PASS V100 exact V99 native DEX/resources/security permissions unchanged; reviewed web assets:',sorted(updates))
