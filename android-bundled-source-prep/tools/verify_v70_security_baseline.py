"""Independent V70 native-security baseline for web-only successors. V63 guard remains unchanged."""
import argparse, hashlib, json, pathlib, re, subprocess, zipfile
from manifest_version_only import patch_manifest
from verify_v63_security_baseline import verify_signed
BASE_SHA='ab364e58ce75d01b97693fd229c20d6637eda82948938b0bb277472b0ec3bb4c'
VENDOR='assets/big-brother-dashboard/security-vendor/'
def sha(data):return hashlib.sha256(data).hexdigest()
def require(condition,message):
    if not condition:raise ValueError(message)
def entries(path):
    with zipfile.ZipFile(path) as z:
        names=z.namelist()
        require(len(names)==len(set(names)) and z.testzip() is None,'Duplicate or corrupt APK entry')
        require(not any(re.fullmatch(r'META-INF/[^/]+\.(SF|RSA|DSA|EC)',n,re.I) for n in names),'Unexpected V1 signature entries')
        return {n:z.read(n) for n in names if not n.endswith('/')}
def check_payload(baseline,candidate,code,approved_delta):
    require(sha(pathlib.Path(baseline).read_bytes())==BASE_SHA,'Not the verified published V70 APK')
    require(30070<code<30100,'Version outside reviewed version range')
    original,updated=entries(baseline),entries(candidate)
    require(set(original)<=set(updated),'Existing V70 entries missing')
    immutable=lambda n:not n.startswith('assets/') or n.startswith(VENDOR) or n.startswith('assets/dexopt/')
    require({n for n in original if immutable(n)}=={n for n in updated if immutable(n)},'Native or security vendor entry set changed')
    for n,data in original.items():
        if n=='AndroidManifest.xml':
            require(updated[n]==patch_manifest(data,code,f'3.0.{code-30000}-bundled-dev',baseline_code=30070),'Manifest changed beyond version attributes')
        elif immutable(n):require(updated[n]==data,'Native, profile, or protected asset changed: '+n)
    require(isinstance(approved_delta,dict),'Approved asset delta must be a JSON object')
    changed={n:{'before':sha(original[n]) if n in original else None,'after':sha(updated[n])} for n in updated if n!='AndroidManifest.xml' and (n not in original or updated[n]!=original[n])}
    require(all(n.startswith('assets/') and not immutable(n) for n in changed),'Non-web asset delta')
    require(changed==approved_delta,'Exact approved asset delta mismatch')
    lock=json.loads(pathlib.Path(__file__).with_name('security-vendor-lock.json').read_text())
    for name,pin in lock.items():
        require(sha(original[VENDOR+name])==pin['sha256']==sha(updated[VENDOR+name]),'Security vendor digest mismatch: '+name)
        for url in pin.get('replaces',[pin['url']]+pin.get('aliases',[])):
            for n,data in updated.items():
                if n.startswith('assets/') and not n.startswith(VENDOR) and n.endswith(('.html','.js','.mjs','.css')):
                    require(url.encode() not in data,'Remote dependency restored: '+n)
    print('PASS V70 immutable native code, manifest-only version, profiles, security-vendor locks and exact approved asset delta')
if __name__=='__main__':
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument('baseline',type=pathlib.Path);p.add_argument('candidate',type=pathlib.Path);p.add_argument('version_code',type=int)
    p.add_argument('--approved-delta',required=True,type=pathlib.Path,help='Reviewed cumulative asset changes from immutable V70: path -> {before: SHA256 or null, after: SHA256}')
    p.add_argument('--build-tools',required=True)
    a=p.parse_args();check_payload(a.baseline,a.candidate,a.version_code,json.loads(a.approved_delta.read_text()));verify_signed(a.baseline,a.build_tools);verify_signed(a.candidate,a.build_tools)
    print('PASS V70 baseline and candidate signer and alignment')
