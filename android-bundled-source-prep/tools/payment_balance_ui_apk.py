"""Scoped UI-only release from the already published v3.0.45 APK."""
import hashlib, json, os, pathlib, re, subprocess, sys, tempfile, zipfile
from manifest_version_only import patch_manifest

REVISION = "20261217-payment-balance1"
BASELINE = 30045
PACKAGE = "com.bigbrother.online.bundleddev"
ROOT = "assets/big-brother-invoice-generator/"
DASH = "assets/big-brother-dashboard/"
PINS = {
    "split-payment-v1.js": ("4cda2ace08d9ab8334cdd9322b632a47618f125e", "16a4b49ef9b0ab69194f0369a415e0acc0ebe782"),
    "invoice-bank-currency-equivalent-v1.js": ("984664dc332c5a6a6e42f1a2a188edc71d78f930", "b11e4c1052a8c9715b52d3659dae686c99ff003b"),
}
def approved_sources():
    result = {}
    with tempfile.TemporaryDirectory() as tmp:
        subprocess.run(["git","init","-q",tmp],check=True)
        for filename,(commit,blob) in PINS.items():
            subprocess.run(["git","-C",tmp,"fetch","--quiet","--depth=1","https://github.com/angsokhey11-cloud/big-brother-invoice-generator.git",commit],check=True)
            data=subprocess.check_output(["git","-C",tmp,"show",commit+":"+filename])
            assert hashlib.sha1(b"blob "+str(len(data)).encode()+b"\0"+data).hexdigest()==blob, "Unexpected approved source bytes"
            assert b"angsokhey11-cloud.github.io" not in data
            result[ROOT+filename]=data
    return result

def one(source, pattern, replacement, label):
    out,n=re.subn(pattern,lambda m:replacement,source)
    assert n==1, "Unexpected marker: "+label+" ("+str(n)+")"
    return out

def expected(old, sources):
    result=dict(sources)
    code=int(os.environ["BB_STABLE_VERSION_CODE"])
    name=os.environ["BB_STABLE_VERSION_NAME"]+"-bundled-dev"
    result["AndroidManifest.xml"]=patch_manifest(old.read("AndroidManifest.xml"),code,name,BASELINE)
    for filename in ("index.html","mobile.html"):
        path=ROOT+filename
        source=old.read(path).decode()
        for script in PINS:
            source=one(source,re.escape(script)+r"\?v=[A-Za-z0-9-]+",script+"?v="+REVISION,path+script)
        result[path]=source.encode()
    for filename in ("mobile.js","mobile-main-menu-stockcontrol-v5.js"):
        path=DASH+filename
        source=old.read(path).decode()
        source=one(source,r"big-brother-invoice-generator/mobile\.html\?embed=1&v=[A-Za-z0-9-]+","big-brother-invoice-generator/mobile.html?embed=1&v="+REVISION,path)
        result[path]=source.encode()
    path=DASH+"mobile.html"
    source=old.read(path).decode()
    for script in ("mobile.js","mobile-main-menu-stockcontrol-v5.js"):
        source=one(source,re.escape(script)+r"\?v=20261215-wallet-round2",script+"?v="+REVISION,path+script)
    result[path]=source.encode()
    path=DASH+"sw.js"
    source=old.read(path).decode()
    source=one(source,r"const CACHE='bb-mobile-shell-bundled-[a-f0-9]{20}';","const CACHE='bb-mobile-shell-bundled-payment-balance1';",path)
    for script in ("mobile.js","mobile-main-menu-stockcontrol-v5.js"):
        marker=script+"?v=20261215-wallet-round2"
        assert source.count(marker)==2, "Unexpected service worker cache marker "+script
        source=source.replace(marker,script+"?v="+REVISION)
    result[path]=source.encode()
    assert len(result)==9
    assert all(old.read(p)!=v for p,v in result.items()),"Expected all nine scoped files to change"
    return result

def validate_base(path, manifest_path):
    m=json.loads(pathlib.Path(manifest_path).read_text())
    assert m["versionCode"]==BASELINE and m["package"]==PACKAGE and m["name"]=="BIG-BROTHER-Online-Bundled-DEV-30045.apk"
    assert m["channel"]=="bundled-online-dev" and m["size"]==pathlib.Path(path).stat().st_size
    assert hashlib.sha256(pathlib.Path(path).read_bytes()).hexdigest()==m["sha256"],"Published baseline checksum mismatch"
    return m["sha256"]

mode, baseline, manifest, target, sources_dir=sys.argv[1:6]
base_sha=validate_base(baseline,manifest)
folder=pathlib.Path(sources_dir);folder.mkdir(parents=True,exist_ok=True)
if mode=="build":
    sources=approved_sources()
    for p,data in sources.items(): (folder/pathlib.Path(p).name).write_bytes(data)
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
        print("PASS exact nine-entry delta; all remaining files including native DEX, libraries, permissions, history, paper numbering and AR unchanged")
        print("Verified v3.0.45 baseline SHA256:",base_sha)
    else: raise ValueError(mode)
