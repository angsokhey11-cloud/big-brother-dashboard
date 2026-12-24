"""Independent V68 native-security baseline for web-only successors. V63 guard remains unchanged."""
import argparse, hashlib, json, pathlib, re, subprocess, zipfile
from manifest_version_only import patch_manifest
from verify_v63_security_baseline import verify_signed
BASE_SHA='aaea6edef7ddd8265ef61cadf0e0e57bc0dc3b5e0d9325b52a289fc46aeb7552'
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
def check_payload(baseline,candidate,code):
    require(sha(pathlib.Path(baseline).read_bytes())==BASE_SHA,'Not the verified published V68 APK')
    require(30068<code<30100,'Version outside reviewed version range')
    original,updated=entries(baseline),entries(candidate)
    require(set(original)<=set(updated),'Existing V68 entries missing')
    immutable=lambda n:not n.startswith('assets/') or n.startswith(VENDOR) or n.startswith('assets/dexopt/')
    require({n for n in original if immutable(n)}=={n for n in updated if immutable(n)},'Native or security vendor entry set changed')
    for n,data in original.items():
        if n=='AndroidManifest.xml':
            require(updated[n]==patch_manifest(data,code,f'3.0.{code-30000}-bundled-dev',baseline_code=30068),'Manifest changed beyond version attributes')
        elif immutable(n):require(updated[n]==data,'Native, profile, or protected asset changed: '+n)
    lock=json.loads(pathlib.Path(__file__).with_name('security-vendor-lock.json').read_text())
    for name,pin in lock.items():
        require(sha(original[VENDOR+name])==pin['sha256']==sha(updated[VENDOR+name]),'Security vendor digest mismatch: '+name)
        for url in pin.get('replaces',[pin['url']]+pin.get('aliases',[])):
            for n,data in updated.items():
                if n.startswith('assets/') and not n.startswith(VENDOR) and n.endswith(('.html','.js','.mjs','.css')):
                    require(url.encode() not in data,'Remote dependency restored: '+n)
    print('PASS V68 immutable native code, manifest-only version, profiles and security-vendor locks')
if __name__=='__main__':
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument('baseline',type=pathlib.Path);p.add_argument('candidate',type=pathlib.Path);p.add_argument('version_code',type=int)
    p.add_argument('--build-tools',required=True)
    a=p.parse_args();check_payload(a.baseline,a.candidate,a.version_code);verify_signed(a.baseline,a.build_tools);verify_signed(a.candidate,a.build_tools)
    print('PASS V68 baseline and candidate signer and alignment')
