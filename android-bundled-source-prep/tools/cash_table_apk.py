"""Scoped purchase workspace release from published Android v3.0.57."""
import hashlib, json, os, pathlib, re, subprocess, sys, tempfile, zipfile
from manifest_version_only import patch_manifest
REVISION = "20261217-prefill-lock1"
BASELINE = 30057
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
    "big-brother-purchase-payable-invoice/index.html": [
        "d26fa4c738572d74d2a3d6a00feb42ca9296840e",
        "f5ef92e3a12b0afc7896393f91c9db9d158b02a6"
    ],
    "big-brother-puchase-history/index.html": [
        "dbf6f1ade8bc76fe483528ad6d17e28913545aac",
        "f8e2311016c11a668aae38a3a94695ee5c0934b1"
    ],
    "big-brother-purchase-payment-history/index.html": [
        "1d00b308e29655737921fa30dcdfb8ce4b5e7103",
        "9f0d7ca3a4ee95ba95c5911eba856ece6b706c0f"
    ],
    "big-brother-puchase-history/mobile.html": [
        "dbf6f1ade8bc76fe483528ad6d17e28913545aac",
        "867ed7fcb2e60963a281193972977ae12b8d7fb9"
    ],
    "big-brother-purchase-payable-invoice/mobile.html": [
        "d26fa4c738572d74d2a3d6a00feb42ca9296840e",
        "ff443208d8a29987fc3698056cf28b58ec54ac1d"
    ],
    "big-brother-purchase-payment-history/mobile.html": [
        "1d00b308e29655737921fa30dcdfb8ce4b5e7103",
        "a926217afda33bb9a9e5da7d18f29ca78c88b058"
    ],
    "big-brother-puchase-history/purchase-edit-v1.js": [
        "dbf6f1ade8bc76fe483528ad6d17e28913545aac",
        "36e12a7840848499ce7f0b5f13a509a9689e65d3"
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
        if (src/filename).is_file():
            data=(src/filename).read_bytes()
        else:
            if not (src/'.git').is_dir():
                subprocess.run(['git','init','-q',str(src)],check=True)
                subprocess.run(['git','-C',str(src),'fetch','--depth=1','https://github.com/angsokhey11-cloud/'+project+'.git',revision],check=True)
            data=subprocess.check_output(['git','-C',str(src),'show',revision+':'+filename])
        assert hashlib.sha1(b'blob '+str(len(data)).encode()+b'\0'+data).hexdigest()==blob,path
        data=data.replace(b'https://angsokhey11-cloud.github.io/',b'https://app.bigbrother.test/')
        assert b'angsokhey11-cloud.github.io' not in data,path
        if filename.endswith('.js'):
            subprocess.run(['node','--check'],input=data,check=True)
        if filename=='purchase-edit-v1.js': assert b'quantityEditVersion' in data and b'receivedQty' in data
        if project.endswith('payable-invoice') and filename=='index.html': assert b'batchTender' in data and b'settleCurrency' in data
        if filename=='index.html': assert b'visibleCount=30' in data and b'p_limit:null' in data
        changes[ROOT+path]=data
    assert len(changes)==8 and all(old.read(p)!=data for p,data in changes.items())
    return changes

def validate_base(path, manifest_path):
    m=json.loads(pathlib.Path(manifest_path).read_text())
    assert m["versionCode"]==BASELINE and m["package"]==PACKAGE and m["name"]=="BIG-BROTHER-Online-Bundled-DEV-30057.apk"
    assert m["channel"]=="bundled-online-dev" and m["size"]==pathlib.Path(path).stat().st_size
    assert hashlib.sha256(pathlib.Path(path).read_bytes()).hexdigest()==m["sha256"],"Published baseline checksum mismatch"
    assert m["sha256"]=="8613d798324b7967ca83a773987ae2a231c1a8c79ad6546bac5b34bbca049868"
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
        print("PASS exact 8-entry delta; all remaining files including stock helpers, native DEX, libraries, permissions and unrelated modules unchanged")
        print("Verified v3.0.57 baseline SHA256:",base_sha)
    else: raise ValueError(mode)
