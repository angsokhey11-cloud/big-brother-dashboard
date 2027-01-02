"""V98: only reviewed Stock Adjustment permission and navigation assets, V97 security identity."""
import copy,hashlib,sys,zipfile
from pathlib import Path
from verify_v70_security_baseline import entries,require,patch_manifest
from stock_adjustment_permission_v98 import patch_assets
base,previous,output=map(Path,sys.argv[1:])
require(hashlib.sha256(previous.read_bytes()).hexdigest()=='00be7dc3556ecaea1a52fdd54bef9a8d353eba4573c67f292580e426b76f019e','Wrong V97 baseline')
original,before=entries(base),entries(previous)
require(before['AndroidManifest.xml']==patch_manifest(original['AndroidManifest.xml'],30097,'3.0.97-bundled-dev',baseline_code=30070),'Unexpected V97 manifest')
updates={'assets/'+k:v.encode('utf-8') for k,v in patch_assets(lambda rel:before['assets/'+rel].decode('utf-8')).items()}
updates['AndroidManifest.xml']=patch_manifest(original['AndroidManifest.xml'],30098,'3.0.98-bundled-dev',baseline_code=30070)
with zipfile.ZipFile(previous) as src,zipfile.ZipFile(output,'w',allowZip64=False) as dst:
    for info in src.infolist():dst.writestr(copy.copy(info),updates.get(info.filename,src.read(info)))
after=entries(output)
require(set(after)==set(before),'APK file inventory changed')
require({n for n in after if after[n]!=before[n]}==set(updates),'Unreviewed APK delta')
require(all(n=='AndroidManifest.xml' or n.startswith('assets/big-brother-stock-managemenet/') or n.startswith('assets/big-brother-dashboard/') for n in updates),'Unexpected scope')
print('PASS V98 exact V97 native DEX/resources/security permissions unchanged; reviewed web assets:',sorted(updates))
