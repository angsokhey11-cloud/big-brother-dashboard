"""Only the reviewed V2 stock report and manifest version change after the audited V94 build."""
import copy, sys, zipfile
from pathlib import Path
from verify_v70_security_baseline import entries, require, patch_manifest
from beginning_stock_overlay_v95 import apply
base, previous, output = map(Path, sys.argv[1:])
original = entries(base)
before = entries(previous)
path = 'assets/big-brother-stock-report/index.html'
require(before['AndroidManifest.xml']==patch_manifest(original['AndroidManifest.xml'],30094,'3.0.94-bundled-dev',baseline_code=30070),'Unexpected V94 manifest')
updated = apply(before[path])
manifest = patch_manifest(original['AndroidManifest.xml'],30095,'3.0.95-bundled-dev',baseline_code=30070)
with zipfile.ZipFile(previous) as src, zipfile.ZipFile(output,'w',allowZip64=False) as dst:
    for info in src.infolist():
        data = updated if info.filename==path else manifest if info.filename=='AndroidManifest.xml' else src.read(info)
        dst.writestr(copy.copy(info),data)
after = entries(output)
require(set(after)==set(before),'APK file inventory changed')
require({n for n in after if after[n]!=before[n]}=={path,'AndroidManifest.xml'},'Unreviewed V95 delta')
print('PASS V95 exact audited V94 native payload with beginning stock UI and version-only manifest delta')
