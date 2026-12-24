"""Exercise V70 guard with temporary, unsigned synthetic successors. Never publish these fixtures."""
import pathlib,sys,tempfile,zipfile
from verify_v70_security_baseline import entries,check_payload,sha
from manifest_version_only import patch_manifest

def write(path,payload):
    with zipfile.ZipFile(path,'w',compression=zipfile.ZIP_DEFLATED) as z:
        for name,data in payload.items():z.writestr(name,data)

def reject(baseline,path,version,approved):
    try:check_payload(baseline,path,version,approved)
    except (ValueError,AssertionError):return
    raise AssertionError('Unapproved successor accepted')

def main():
    baseline=pathlib.Path(sys.argv[1])
    original=entries(baseline)
    payload=dict(original)
    payload['AndroidManifest.xml']=patch_manifest(original['AndroidManifest.xml'],30071,'3.0.71-bundled-dev',baseline_code=30070)
    asset='assets/big-brother-dashboard/mobile.html'
    assert asset in payload
    with tempfile.TemporaryDirectory() as folder:
        p=pathlib.Path(folder)/'fixture.apk'
        write(p,payload)
        check_payload(baseline,p,30071,{})
        payload[asset]+=b'\n<!-- synthetic guard test only -->\n'
        approved={asset:{'before':sha(original[asset]),'after':sha(payload[asset])}}
        write(p,payload)
        check_payload(baseline,p,30071,approved)
        reject(baseline,p,30071,{})
        payload['classes.dex']+=b'fixture'
        write(p,payload)
        reject(baseline,p,30071,approved)
        payload['classes.dex']=original['classes.dex']
        rejected_vendor=next(n for n in payload if n.startswith('assets/big-brother-dashboard/security-vendor/'))
        payload[rejected_vendor]+=b'fixture'
        write(p,payload)
        reject(baseline,p,30071,approved)
        payload[rejected_vendor]=original[rejected_vendor]
        payload['AndroidManifest.xml']=original['AndroidManifest.xml']
        write(p,payload)
        reject(baseline,p,30071,approved)
        reject(baseline,p,30100,approved)
    print('PASS V70 successor guard: authorized asset delta, reject unapproved asset, native, vendor and manifest changes')

if __name__=='__main__':main()
