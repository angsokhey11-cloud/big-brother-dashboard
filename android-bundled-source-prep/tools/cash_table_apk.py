"""Scoped Batch workspace UI-only release from published Android v3.0.54."""
import hashlib, json, os, pathlib, re, subprocess, sys, tempfile, zipfile
from manifest_version_only import patch_manifest
REVISION = "20261217-prefill-lock1"
BASELINE = 30054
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

REPORT_REVISION = '1dbb5edd1c6a89217eb0554d68eb6bc17a8f2771'
REPORT_FILES = {
    "batch-v2-page.js": "5f543227d9639bb60738eb07b75dda30370c22243e7626c0468d22aaf77329da",
    "batch-mobile.html": "06398e2866885299cf8c890b387094915bade5b6f0c5bde8aa56fdba78a0e03f",
    "closed-batch-mobile.html": "adacd8fa0d58feefd5171842c1d6a45e8ef87d513610c0dc6bb0664d729dac4b"
}
REPORT = ROOT+"big-brother-stock-report/"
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
        changes[REPORT+path]=data
    assert len(changes)==4 and all(old.read(p)!=data for p,data in changes.items())
    return changes

def validate_base(path, manifest_path):
    m=json.loads(pathlib.Path(manifest_path).read_text())
    assert m["versionCode"]==BASELINE and m["package"]==PACKAGE and m["name"]=="BIG-BROTHER-Online-Bundled-DEV-30054.apk"
    assert m["channel"]=="bundled-online-dev" and m["size"]==pathlib.Path(path).stat().st_size
    assert hashlib.sha256(pathlib.Path(path).read_bytes()).hexdigest()==m["sha256"],"Published baseline checksum mismatch"
    assert m["sha256"]=="9f306c5f3396a0778460db1cc18b40e90d523decaed8956901a69779c74e7dd5"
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
        print("PASS exact 4-entry delta; all remaining files including payment helpers, native DEX, libraries, permissions and unrelated modules unchanged")
        print("Verified v3.0.54 baseline SHA256:",base_sha)
    else: raise ValueError(mode)
