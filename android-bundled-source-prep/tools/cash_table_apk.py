"""Scoped purchase workspace release from published Android v3.0.56."""
import hashlib, json, os, pathlib, re, subprocess, sys, tempfile, zipfile
from manifest_version_only import patch_manifest
REVISION = "20261217-prefill-lock1"
BASELINE = 30056
PACKAGE = "com.bigbrother.online.bundleddev"
ROOT = "assets/"
DASH = ROOT+"big-brother-dashboard/"
KEYIN = ROOT+"big-brother-stock-managemenet/"
PINS = {
    "big-brother-stock-allocation/back-sale-mobile.html": [
        "796ed946d5a31343991af30da4d11903ebc167cc",
        "8cf77a21439f6dc8e9e81716d3104036222b84b8"
    ],
    "big-brother-stock-allocation/mobile.html": [
        "796ed946d5a31343991af30da4d11903ebc167cc",
        "b6361a074435ba8a0f0345447bd6447b0f28ff48"
    ],
    "big-brother-stock-allocation/batch-transfer.html": [
        "796ed946d5a31343991af30da4d11903ebc167cc",
        "24d9dbe3c7f84909eec20f0b4ffec0864872220a"
    ],
    "big-brother-stock-allocation/batch-transfer-mobile.html": [
        "796ed946d5a31343991af30da4d11903ebc167cc",
        "42908520b135f7c70066448c4a39f1f4861bc152"
    ],
    "big-brother-stock-managemenet/back-sale-prefill-v1.js": [
        "729748d5f3ab2a65540236e8ae332811c781a065",
        "7ae90d4a3af9ffec3a547b170d1f812db6512ab5"
    ]
}

REPORT_REVISION = '8c98bb5cf7d7e0654e5774f5d579143174302974'
REPORT_FILES = {
    "closed-batch-mobile.html": "52db7fc00f9be1e104f8b35c846d2baf59b70442fd8966f129bc17e0f8ad80c9",
    "batch-mobile.html": "e0c0e89341dffe65d28d94465f228a65b60c2dcd61e32f5c2f989c72493212fb"
}
REPORT = ROOT+"big-brother-stock-report/"
PURCHASE_FILES = {
    "big-brother-purchase-payable-invoice/mobile.html": [
        "9fb32b69265a2dec5c88840631f7a94fade0251c",
        "7f564badaf6deb7133e9b2c3913c6127b01d5737"
    ],
    "big-brother-purchase-payable-invoice/index.html": [
        "9fb32b69265a2dec5c88840631f7a94fade0251c",
        "f985b31bd353a5b4e12cbd06f08785a628d1ef85"
    ],
    "big-brother-purchase-payment-history/mobile.html": [
        "21a244deb3cd8f359a3d24ee5b716fac3d9c6ff6",
        "c51455af3b4a843a9e48c237c1751a62034336ca"
    ],
    "big-brother-purchase-payment-history/index.html": [
        "21a244deb3cd8f359a3d24ee5b716fac3d9c6ff6",
        "ea4b9a05bf116e56faffb79a474f26deb545a60f"
    ],
    "big-brother-purchase-recorder/mobile-purchase.js": [
        "f160c05ed1acd7ea299843ce5e86427a24302270",
        "8644481ce38f2d12e53c06aa981da153598ef86f"
    ],
    "big-brother-puchase-history/purchase-edit-v1.js": [
        "7bbf4725f5b9399e16adcd1e61e70d6914c7494a",
        "2bce8bb5c94105738699520cd0630c6ea08b24bf"
    ],
    "big-brother-purchase-recorder/mobile.html": [
        "f160c05ed1acd7ea299843ce5e86427a24302270",
        "8eaf55d132123eed94bea3bd4ab33a9872bb28c5"
    ],
    "big-brother-puchase-history/index.html": [
        "7bbf4725f5b9399e16adcd1e61e70d6914c7494a",
        "86d2decb4345641b00b341437db750d48f473772"
    ],
    "big-brother-purchase-recorder/index.html": [
        "f160c05ed1acd7ea299843ce5e86427a24302270",
        "dbe8f938238c698643a3753115e5f927a596639a"
    ],
    "big-brother-puchase-history/mobile.html": [
        "7bbf4725f5b9399e16adcd1e61e70d6914c7494a",
        "7a991651270b0e0e1ed708265dac6e039011f0bc"
    ]
}
def expected(old,sources):
    for path,data in sources.items():
        assert old.read(path)==data
    code=int(os.environ["BB_STABLE_VERSION_CODE"])
    name=os.environ["BB_STABLE_VERSION_NAME"]+"-bundled-dev"
    changes={"AndroidManifest.xml":patch_manifest(old.read("AndroidManifest.xml"),code,name,BASELINE)}
    repo=pathlib.Path(sys.argv[6])
    assert os.environ['BB_REPORT_REVISION']==REPORT_REVISION
    for path,digest in REPORT_FILES.items():
        data=(repo/path).read_bytes()
        assert hashlib.sha256(data).hexdigest()==digest and b'angsokhey11-cloud.github.io' not in data,path
        assert old.read(REPORT+path)==data, path
    folder=repo.parent/'purchase-sources'
    for path,(revision,blob) in PURCHASE_FILES.items():
        project,filename=path.split('/')
        src=folder/project
        if not src.exists():
            subprocess.run(['git','init','-q',str(src)],check=True)
            subprocess.run(['git','-C',str(src),'fetch','--depth=1','https://github.com/angsokhey11-cloud/'+project+'.git',revision],check=True)
        data=subprocess.check_output(['git','-C',str(src),'show',revision+':'+filename])
        assert hashlib.sha1(b'blob '+str(len(data)).encode()+b'\0'+data).hexdigest()==blob,path
        data=data.replace(b'https://angsokhey11-cloud.github.io/',b'https://app.bigbrother.test/')
        assert b'angsokhey11-cloud.github.io' not in data,path
        if filename.endswith('.js'):
            subprocess.run(['node','--check'],input=data,check=True)
        if filename=='purchase-edit-v1.js': assert b'editStamp' in data and b'peRate' in data
        if project.endswith('payable-invoice') and filename=='index.html': assert b'batchTender' in data and b'settleCurrency' in data
        if project.endswith('recorder') and filename=='mobile-purchase.js': assert b'mobileRate' in data and b'supplierEdit' in data
        changes[ROOT+path]=data
    assert len(changes)==11 and all(old.read(p)!=data for p,data in changes.items())
    return changes

def validate_base(path, manifest_path):
    m=json.loads(pathlib.Path(manifest_path).read_text())
    assert m["versionCode"]==BASELINE and m["package"]==PACKAGE and m["name"]=="BIG-BROTHER-Online-Bundled-DEV-30056.apk"
    assert m["channel"]=="bundled-online-dev" and m["size"]==pathlib.Path(path).stat().st_size
    assert hashlib.sha256(pathlib.Path(path).read_bytes()).hexdigest()==m["sha256"],"Published baseline checksum mismatch"
    assert m["sha256"]=="d658e5ccaf359bb90a96bfc5a71e10caaff52f378071f85f297242a62df6869e"
    return m["sha256"]

mode, baseline, manifest, target, sources_dir=sys.argv[1:6]
base_sha=validate_base(baseline,manifest)
folder=pathlib.Path(sources_dir);folder.mkdir(parents=True,exist_ok=True)
if mode=="build":
    with zipfile.ZipFile(baseline) as old:
        sources={ROOT+p:old.read(ROOT+p) for p in PINS}
    for p,data in sources.items():
        target_file=folder/p.removeprefix(ROOT)
        target_file.parent.mkdir(parents=True,exist_ok=True)
        target_file.write_bytes(data)
else:
    sources={ROOT+p:(folder/p).read_bytes() for p in PINS}
    for p,(_,blob) in PINS.items():
        data=sources[ROOT+p]
        assert hashlib.sha1(b"blob "+str(len(data)).encode()+b"\0"+data).hexdigest()==blob
with zipfile.ZipFile(baseline) as old:
    names=old.namelist()
    assert len(names)==len(set(names))
    assert not any(re.fullmatch(r"META-INF/[^/]+\.(?:SF|RSA|DSA|EC)",p,re.I) for p in names)
    replacements=expected(old,sources)
    assert set(replacements)<=set(names)
    if mode=="build":
        with zipfile.ZipFile(target,"w",allowZip64=False) as out:
            for info in old.infolist():
                out.writestr(info,replacements.get(info.filename,old.read(info.filename)))
    elif mode=="audit":
        with zipfile.ZipFile(target) as final:
            assert len(final.namelist())==len(set(final.namelist()))
            assert set(final.namelist())==set(names)
            for p in names:
                assert final.read(p)==replacements.get(p,old.read(p)), "Unexpected APK bytes: "+p
        print("PASS exact 11-entry delta; all remaining files including stock helpers, native DEX, libraries, permissions and unrelated modules unchanged")
        print("Verified v3.0.56 baseline SHA256:",base_sha)
    else: raise ValueError(mode)
