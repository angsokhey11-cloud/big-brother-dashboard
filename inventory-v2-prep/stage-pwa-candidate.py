#!/usr/bin/env python3
"""Add PWA-only cache changes to the exact shared candidate overlay."""
import hashlib
import json
from pathlib import Path
import subprocess
import sys

ROOT=Path(__file__).resolve().parent
DASH='big-brother-dashboard'
PINS={'mobile.html':'524ca5ccb5fea636c5d3913cdd9afdc8fa8c2feb',
      'sw.js':'747b70333f7da19ea10261c9bf9b067ecea686ae'}
VERSION='20261228-inventory-v2-prep'
VERSIONS={
 'mobile.js':'20261223-flow-init1',
 'mobile-main-menu-stockcontrol-v5.js':'20261225-mobile1',
 'mobile-main-menu-v3.js':'20261223-flow-init1',
}
def blob(data):
    return hashlib.sha1(b'blob '+str(len(data)).encode()+b'\0'+data).hexdigest()

def pwa(src,out):
    changes=[]
    for name,expected in PINS.items():
        original=(src/DASH/name).read_bytes()
        if blob(original)!=expected: raise RuntimeError('PWA shell source drift: '+name)
        code=original.decode('utf-8')
        for script,old in VERSIONS.items():
            code=code.replace(script+'?v='+old,script+'?v='+VERSION)
        if name=='sw.js':
            assert code.count("const CACHE='bb-mobile-shell-v214-cash-expense';")==1
            code=code.replace("const CACHE='bb-mobile-shell-v214-cash-expense';","const CACHE='bb-mobile-shell-v215-inventory-v2-prep';")
            marker="    const critical=new Set([\n"
            assert code.count(marker)==1
            code=code.replace(marker,marker+"      './mobile-main-menu-v3.js?v="+VERSION+"',\n")
            assert code.count("mobile.js?v="+VERSION)>=2
            assert code.count("mobile-main-menu-stockcontrol-v5.js?v="+VERSION)>=2
        payload=code.encode('utf-8')
        assert payload!=original
        (out/DASH/name).write_bytes(payload)
        changes.append({'repository':DASH,'path':name,'sourceBlob':expected,'candidateBlob':blob(payload)})
    manifest=out/'candidate-overlay-manifest.json'
    entries=json.loads(manifest.read_text())
    assert len(entries)==44
    entries+=changes
    manifest.write_text(json.dumps(sorted(entries,key=lambda e:(e['repository'],e['path'])),indent=2)+'\n',encoding='utf-8',newline='\n')
    print('PASS PWA-specific cache and shell changes; 46-file PWA candidate overlay')

if __name__=='__main__':
    if len(sys.argv)!=3: raise SystemExit('Usage: stage-pwa-candidate.py <source-directory> <new-output-directory>')
    src,out=map(Path,sys.argv[1:])
    subprocess.run([sys.executable,ROOT/'stage-client-candidate.py',src,out],check=True)
    pwa(src,out)
