"""Apply reviewed source deltas only; preserve native-specific edits and fail closed."""
import json,subprocess,tempfile,hashlib,re
from pathlib import Path
def git(*a):return subprocess.check_output(['git',*map(str,a)])
def digest(b):return hashlib.sha256(b).hexdigest()
def merge(current,old,new,key):
    if current==old:return new
    if current==new:return current
    # Dashboard routes have native-specific URLs and injected metadata on the very same lines.
    # Match only supplier labels, never route IDs or URLs.
    if key in ('big-brother-dashboard/legacy-dashboard-v3.40.html','big-brother-dashboard/mobile.js'):
        for a,b in [(b'Clients/Suppliers',b'Suppliers'),(b'Clients Editor',b'Suppliers Editor'),(b'All Clients Details',b'All Suppliers Details'),(b'Client Details',b'Supplier Details'),(b'Add Client',b'Add Supplier'),(b'Client Products',b'Supplier Products'),(b'Client Payable',b'Supplier Payable')]:
            current=current.replace(a,b)
        return current
    with tempfile.TemporaryDirectory() as tmp:
        p=Path(tmp)
        for k,v in [('current',current),('old',old),('new',new)]:(p/k).write_bytes(v)
        r=subprocess.run(['git','merge-file','-p',str(p/'current'),str(p/'old'),str(p/'new')],capture_output=True)
        if r.returncode:raise ValueError('Native merge conflict: '+key)
        return r.stdout
def apply(base,pins):
    base=Path(base); cfg=json.loads(Path(pins).read_text()); updates={}
    with tempfile.TemporaryDirectory() as tmp:
        root=Path(tmp)
        for name in sorted(set(x['module'] for x in cfg)):
            group=[x for x in cfg if x['module']==name];folder=root/name;folder.mkdir()
            git('-C',folder,'init','-q');git('-C',folder,'remote','add','origin','https://github.com/angsokhey11-cloud/'+name+'.git')
            for rev in set(x[k] for x in group for k in ('before','after')):
                git('-C',folder,'fetch','-q','--depth=1','origin',rev)
                assert git('-C',folder,'rev-parse','FETCH_HEAD').decode().strip()==rev
            for x in group:
                key=name+'/'+x['path']; p=base/key
                if not p.is_file():raise ValueError('Missing bundled path: '+key)
                old=git('-C',folder,'show',x['before']+':'+x['path']);new=git('-C',folder,'show',x['after']+':'+x['path'])
                assert digest(old)==x['beforeSHA'] and digest(new)==x['afterSHA'],key
                result=merge(p.read_bytes(),old,new,key)
                if result!=p.read_bytes():p.write_bytes(result);updates[key]=digest(result)
    return updates
