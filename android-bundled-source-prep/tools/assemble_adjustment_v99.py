"""V99: only reviewed Stock Adjustment permission and navigation assets, V98 security identity."""
import copy,hashlib,sys,zipfile
from pathlib import Path
from verify_v70_security_baseline import entries,require,patch_manifest
from stock_swap_recovery_v99 import patch_assets
base,previous,output=map(Path,sys.argv[1:])
require(hashlib.sha256(previous.read_bytes()).hexdigest()=='862b311f9c23212c4ce9cad15ba2a6f218b63c60eb5d3ab7d633cb32a82583a3','Wrong V98 baseline')
original,before=entries(base),entries(previous)
require(before['AndroidManifest.xml']==patch_manifest(original['AndroidManifest.xml'],30098,'3.0.98-bundled-dev',baseline_code=30070),'Unexpected V98 manifest')
updates={'assets/'+k:v.encode('utf-8') for k,v in patch_assets(lambda rel:before['assets/'+rel].decode('utf-8')).items()}
updates['AndroidManifest.xml']=patch_manifest(original['AndroidManifest.xml'],30099,'3.0.99-bundled-dev',baseline_code=30070)
with zipfile.ZipFile(previous) as src,zipfile.ZipFile(output,'w',allowZip64=False) as dst:
    for info in src.infolist():dst.writestr(copy.copy(info),updates.get(info.filename,src.read(info)))
after=entries(output)
require(set(after)==set(before),'APK file inventory changed')
require({n for n in after if after[n]!=before[n]}==set(updates),'Unreviewed APK delta')
require(all(n=='AndroidManifest.xml' or n.startswith('assets/big-brother-stock-managemenet/') or n.startswith('assets/big-brother-dashboard/') for n in updates),'Unexpected scope')
print('PASS V99 exact V98 native DEX/resources/security permissions unchanged; reviewed web assets:',sorted(updates))
