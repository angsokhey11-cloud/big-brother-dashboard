"""Scoped Daily Cash Collection UI-only release from published Android v3.0.50."""
import hashlib, json, os, pathlib, re, subprocess, sys, tempfile, zipfile
from manifest_version_only import patch_manifest
REVISION = "20261217-prefill-lock1"
BASELINE = 30050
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

CASH_REVISION = '82ea9d7a6262b3a643d79e1aba8a586c11c95581'
CASH_FILES = {
    "mobile.html": "eb15abf14dca26bb4e4f8f3b135ff788704c65f09c19221cb9f089bc18a69522",
    "mobile-daily-cash-ui.js": "10d300d6f835fac4a6038dcf86e5b9f9d7a1e420cfab10928d47a866b374a766",
    "mobile-daily-cash.css": "3ae2b77744f5b7cbc722e2786a524381075078f0ce810df256913a28fba32492"
}
CASH = ROOT+'big-brother-daily-cash-collection/'
def expected(old,sources):
    for path,data in sources.items():
        assert old.read(path)==data
    code=int(os.environ["BB_STABLE_VERSION_CODE"])
    name=os.environ["BB_STABLE_VERSION_NAME"]+"-bundled-dev"
    changes={"AndroidManifest.xml":patch_manifest(old.read("AndroidManifest.xml"),code,name,BASELINE)}
    repo=pathlib.Path(sys.argv[6])
    assert subprocess.check_output(['git','-C',repo,'rev-parse','HEAD']).decode().strip()==CASH_REVISION
    for path,digest in CASH_FILES.items():
        data=(repo/path).read_bytes()
        assert hashlib.sha256(data).hexdigest()==digest and b'angsokhey11-cloud.github.io' not in data,path
        changes[CASH+path]=data
    for path in ('mobile.js','mobile-main-menu-stockcontrol-v5.js','mobile-main-menu-v3.js'):
        src=old.read(DASH+path)
        prefix=b'https://app.bigbrother.test/big-brother-daily-cash-collection/'
        before=prefix+b'mobile.html?embed=1&v=20261220-table1'
        assert src.count(before)==1
        changes[DASH+path]=src.replace(before,prefix+b'mobile.html?embed=1&v=20261220-receipt2')
    for path in ('mobile.html','sw.js'):
        src=old.read(DASH+path)
        for script in (b'mobile.js',b'mobile-main-menu-stockcontrol-v5.js'):
            tag=script+b'?v=20261220-table1'
            assert src.count(tag)==(1 if path=='mobile.html' else 2)
            src=src.replace(tag,script+b'?v=20261220-receipt2')
        if path=='sw.js':
            assert src.count(b'bb-mobile-shell-bundled-dcc-table1')==1
            src=src.replace(b'bb-mobile-shell-bundled-dcc-table1',b'bb-mobile-shell-bundled-receipt2')
        changes[DASH+path]=src
    assert len(changes)==9 and all(old.read(p)!=data for p,data in changes.items())
    return changes

def validate_base(path, manifest_path):
    m=json.loads(pathlib.Path(manifest_path).read_text())
    assert m["versionCode"]==BASELINE and m["package"]==PACKAGE and m["name"]=="BIG-BROTHER-Online-Bundled-DEV-30050.apk"
    assert m["channel"]=="bundled-online-dev" and m["size"]==pathlib.Path(path).stat().st_size
    assert hashlib.sha256(pathlib.Path(path).read_bytes()).hexdigest()==m["sha256"],"Published baseline checksum mismatch"
    assert m["sha256"]=="300c3e347e31ab7ee68887c2869254172d0dce837355aef3628b1320120d24ac"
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
        print("PASS exact 9-entry delta; all remaining files including payment helpers, native DEX, libraries, permissions and unrelated modules unchanged")
        print("Verified v3.0.50 baseline SHA256:",base_sha)
    else: raise ValueError(mode)
