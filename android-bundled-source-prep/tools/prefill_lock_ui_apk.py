"""Scoped prefill UI-only release from published Android v3.0.46."""
import hashlib, json, os, pathlib, re, subprocess, sys, tempfile, zipfile
from manifest_version_only import patch_manifest
REVISION = "20261217-prefill-lock1"
BASELINE = 30046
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
def approved_sources():
    result = {}
    with tempfile.TemporaryDirectory() as tmp:
        subprocess.run(["git","init","-q",tmp],check=True)
        for relative,(commit,blob) in PINS.items():
            repo,filename=relative.split("/",1)
            subprocess.run(["git","-C",tmp,"fetch","--quiet","--depth=1","https://github.com/angsokhey11-cloud/"+repo+".git",commit],check=True)
            data=subprocess.check_output(["git","-C",tmp,"show",commit+":"+filename])
            assert hashlib.sha1(b"blob "+str(len(data)).encode()+b"\0"+data).hexdigest()==blob, "Unexpected approved source bytes"
            assert b"angsokhey11-cloud.github.io" not in data
            result[ROOT+relative]=data
    return result

def one(source, pattern, replacement, label):
    out,n=re.subn(pattern,lambda m:replacement,source)
    assert n==1, "Unexpected marker: "+label+" ("+str(n)+")"
    return out

def expected(old,sources):
    result=dict(sources)
    code=int(os.environ["BB_STABLE_VERSION_CODE"])
    name=os.environ["BB_STABLE_VERSION_NAME"]+"-bundled-dev"
    result["AndroidManifest.xml"]=patch_manifest(old.read("AndroidManifest.xml"),code,name,BASELINE)
    for filename in ("index.html","mobile.html"):
        path=KEYIN+filename
        source=old.read(path).decode()
        previous="20261024-manual-refresh1" if filename=="index.html" else "20261003-damagevisibility1"
        source=one(source,re.escape("back-sale-prefill-v1.js?v="+previous),"back-sale-prefill-v1.js?v="+REVISION,path)
        result[path]=source.encode()
    for filename in ("mobile.js","mobile-main-menu-stockcontrol-v5.js"):
        path=DASH+filename
        source=old.read(path).decode()
        for route in ("big-brother-stock-allocation/mobile.html","big-brother-stock-allocation/batch-transfer-mobile.html","big-brother-stock-allocation/back-sale-mobile.html","big-brother-stock-managemenet/mobile.html"):
            source=one(source,re.escape(route)+r"\?embed=1&v=[A-Za-z0-9-]+",route+"?embed=1&v="+REVISION,path+route)
        result[path]=source.encode()
    for filename in ("mobile.html","sw.js"):
        path=DASH+filename
        source=old.read(path).decode()
        for script in ("mobile.js","mobile-main-menu-stockcontrol-v5.js"):
            marker=script+"?v=20261217-payment-balance1"
            assert source.count(marker)==(1 if filename=="mobile.html" else 2),path+script
            source=source.replace(marker,script+"?v="+REVISION)
        if filename=="sw.js":
            source=one(source,re.escape("const CACHE='bb-mobile-shell-bundled-payment-balance1';"),"const CACHE='bb-mobile-shell-bundled-prefill-lock1';",path)
        result[path]=source.encode()
    assert len(result)==12
    assert all(old.read(p)!=v for p,v in result.items()),"Expected all twelve scoped files to change"
    return result

def validate_base(path, manifest_path):
    m=json.loads(pathlib.Path(manifest_path).read_text())
    assert m["versionCode"]==BASELINE and m["package"]==PACKAGE and m["name"]=="BIG-BROTHER-Online-Bundled-DEV-30046.apk"
    assert m["channel"]=="bundled-online-dev" and m["size"]==pathlib.Path(path).stat().st_size
    assert hashlib.sha256(pathlib.Path(path).read_bytes()).hexdigest()==m["sha256"],"Published baseline checksum mismatch"
    return m["sha256"]

mode, baseline, manifest, target, sources_dir=sys.argv[1:6]
base_sha=validate_base(baseline,manifest)
folder=pathlib.Path(sources_dir);folder.mkdir(parents=True,exist_ok=True)
if mode=="build":
    sources=approved_sources()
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
        print("PASS exact twelve-entry delta; all remaining files including payment helpers, native DEX, libraries, permissions and accounting modules unchanged")
        print("Verified v3.0.46 baseline SHA256:",base_sha)
    else: raise ValueError(mode)
