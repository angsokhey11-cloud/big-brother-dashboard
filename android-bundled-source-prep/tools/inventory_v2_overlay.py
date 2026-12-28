"""Apply the rehearsed 44-file V2 overlay to existing native package assets.
Fetch only pinned source commits and verify each Git blob before applying.
Preserve native-only edits with a strict three-way merge; fail on any conflict.
"""
import hashlib,json,subprocess,tempfile
from pathlib import Path
from collections import defaultdict
from inventory_v2_validate import validate
def blob(data):
    return hashlib.sha1(b'blob '+str(len(data)).encode()+b'\0'+data).hexdigest()
def git(*args,**kw):
    return subprocess.check_output(['git',*map(str,args)],**kw)
def apply(base,platform,release_manifest):
    base=Path(base)
    cfg=json.loads(Path(release_manifest).read_text())
    manifest=cfg['files']
    assert len(manifest)==44 and len({(x['repository'],x['path']) for x in manifest})==44
    groups=defaultdict(list)
    for item in manifest:groups[item['repository']].append(item)
    with tempfile.TemporaryDirectory(prefix='bb-v2-overlay-') as tmp:
        root=Path(tmp); src=root/'src'; overlay=root/'overlay'
        for repo,items in groups.items():
            folder=root/repo
            folder.mkdir()
            git('-C',folder,'init','-q')
            git('-C',folder,'remote','add','origin','https://github.com/angsokhey11-cloud/'+repo+'.git')
            for rev,field,target in [(cfg['before'][repo],'sourceBlob',src),(cfg['after'][repo],'candidateBlob',overlay)]:
                git('-C',folder,'fetch','-q','--depth=1','origin',rev)
                assert git('-C',folder,'rev-parse','FETCH_HEAD').decode().strip()==rev
                for item in items:
                    if not item[field]:continue
                    payload=git('-C',folder,'show',rev+':'+item['path'])
                    assert blob(payload)==item[field],(repo,item['path'],field)
                    p=target/repo/item['path'];p.parent.mkdir(parents=True,exist_ok=True);p.write_bytes(payload)
        for item in manifest:
            key=item['repository']+'/'+item['path'];original=src/key;current=base/key;update=overlay/key
            if not item['sourceBlob']:
                assert not current.exists(),(key,'new path occupied')
                current.parent.mkdir(parents=True,exist_ok=True);current.write_bytes(update.read_bytes());continue
            assert current.is_file(),(key,'missing bundled path')
            if current.read_bytes()==original.read_bytes():
                result=update.read_bytes()
            elif key=='big-brother-dashboard/mobile.js':
                old=b"label:'Pending Borrowed Stock'";new=b"label:'Outstanding Stock Loans'";data=current.read_bytes()
                expected={'Android':'4b00c318f6927ead57dd6fd0a707e1f252cf7d0c','Windows':'ef5ba84933e5214b2d229c9a6b2debd7baecf044'}
                assert blob(data)==expected[platform] and original.read_bytes().replace(old,new)==update.read_bytes()
                assert data.count(old)==1 and any(b"'stock-pending-borrow'" in line and old in line for line in data.splitlines())
                result=data.replace(old,new)
            else:
                r=subprocess.run(['git','merge-file','-p',str(current),str(original),str(update)],capture_output=True)
                assert r.returncode==0,(key,'native merge conflict')
                result=r.stdout
            assert result!=current.read_bytes(),(key,'no updated bytes')
            current.write_bytes(result)
            print('Verified',platform,key,blob(result))
        validate(base,manifest,overlay)
    return manifest

if __name__=='__main__':
    import sys
    apply(sys.argv[1],sys.argv[2],sys.argv[3])
