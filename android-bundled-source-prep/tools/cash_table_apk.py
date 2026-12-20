"""Scoped Daily Cash Collection UI-only release from published Android v3.0.49."""
import hashlib, json, os, pathlib, re, subprocess, sys, tempfile, zipfile
from manifest_version_only import patch_manifest
REVISION = "20261217-prefill-lock1"
BASELINE = 30049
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

CASH_REVISION = '417df4394dd7bb89ca47a8554c5d8542a2d52eaf'
CASH_FILES = {
    "mobile.html": "d8e51cb53560df0dc8bb25b4c099f13e82ed0f0c5b6c3ea6769fccd3a152a880",
    "mobile-daily-cash-ui.js": "caa603f26b3c11efecddda5cad66fb107091f194a72d716d5e425651cd6dab0a",
    "mobile-daily-cash.css": "1772777232d3f314d39d98dbf95a39ccf272690f54f56745c24725904406b9ab",
    "supabase-daily-cash-mobile-adapter.js": "29abc7ac9ba94f80ded836efcfe92899837e2ddb85ced45859154ff3887e1941",
    "admin-close-salesman-refunds-v1.js": "e7c996813b3e1b9024436c3e6a768e051d675a80f2135fe26c1d25252cdb5c72",
    "admin-salesman-refund-overview-v1.js": "b1a7b3839e875408c34f8e8d667c46c84045b2975690b249c5fac0d2112889bf",
    "legacy-google-v4.7.html": "5f4c2589025adfcd61cec7586b4493c11d7ba66ca494f76f0c499d4e4c357a0c",
    "daily-cash-collection-ar-cash-v1.js": "c31160e67bf48cbad46b90e8b529152875fa037f465b0eefb7c957604632a1b7",
    "closing-receipts-v1.js": "15c29eeb2beef7ab64a805a7066519be022171bf017611bd7871c637a69c1ac0"
}
CASH = ROOT+'big-brother-daily-cash-collection/'
RECEIPTS=CASH+'closing-receipts-v1.js'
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
        before=prefix+(b'index.html?embed=1&v=1' if path=='mobile.js' else b'mobile.html?embed=1&v=20260915-1')
        assert src.count(before)==1
        changes[DASH+path]=src.replace(before,prefix+b'mobile.html?embed=1&v=20261220-table1')
    for path in ('mobile.html','sw.js'):
        src=old.read(DASH+path)
        for script in (b'mobile.js',b'mobile-main-menu-stockcontrol-v5.js'):
            tag=script+b'?v=20261217-prefill-lock1'
            assert src.count(tag)==(1 if path=='mobile.html' else 2)
            src=src.replace(tag,script+b'?v=20261220-table1')
        if path=='sw.js':
            assert src.count(b'bb-mobile-shell-bundled-prefill-lock1')==1
            src=src.replace(b'bb-mobile-shell-bundled-prefill-lock1',b'bb-mobile-shell-bundled-dcc-table1')
        changes[DASH+path]=src
    assert len(changes)==15 and all(p==RECEIPTS or old.read(p)!=data for p,data in changes.items())
    return changes

def validate_base(path, manifest_path):
    m=json.loads(pathlib.Path(manifest_path).read_text())
    assert m["versionCode"]==BASELINE and m["package"]==PACKAGE and m["name"]=="BIG-BROTHER-Online-Bundled-DEV-30049.apk"
    assert m["channel"]=="bundled-online-dev" and m["size"]==pathlib.Path(path).stat().st_size
    assert hashlib.sha256(pathlib.Path(path).read_bytes()).hexdigest()==m["sha256"],"Published baseline checksum mismatch"
    assert m["sha256"]=="81b2b58f185659066b5e066e5682205dbc4173a4ee617e44af3fcdaf37193836"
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
    assert set(replacements)-set(names)=={RECEIPTS}
    if mode=="build":
        with zipfile.ZipFile(target,"w",allowZip64=False) as out:
            for info in old.infolist():
                out.writestr(info,replacements.get(info.filename,old.read(info.filename)))
            out.writestr(RECEIPTS,replacements[RECEIPTS],compress_type=zipfile.ZIP_DEFLATED)
    elif mode=="audit":
        with zipfile.ZipFile(target) as final:
            assert len(final.namelist())==len(set(final.namelist()))
            assert set(final.namelist())==set(names)|{RECEIPTS}
            assert final.read(RECEIPTS)==replacements[RECEIPTS]
            for p in names:
                assert final.read(p)==replacements.get(p,old.read(p)), "Unexpected APK bytes: "+p
        print("PASS exact 15-entry delta; all remaining files including payment helpers, native DEX, libraries, permissions and unrelated modules unchanged")
        print("Verified v3.0.49 baseline SHA256:",base_sha)
    else: raise ValueError(mode)
