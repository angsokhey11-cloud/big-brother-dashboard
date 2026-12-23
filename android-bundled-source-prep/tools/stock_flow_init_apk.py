"""V67 Stock-Flow UI-only update from exact published V66; V63 is the immutable security reference."""
import argparse, copy, pathlib, re, zipfile
from manifest_version_only import patch_manifest
from verify_v63_security_baseline import BASE_SHA, check_payload, require, sha
V66_SHA="84fc781ee8be481f9ca3e3f5ad6df6bb35e114c648d3befec1285c8c5e7cabcf"
PREFIX="assets/big-brother-stock-managemenet/"
FILES=("index.html","mobile.html","legacy-google-v3.html","desktop-keyin-parity-v1.js","stock-flow.js")
def run(mode, baseline, previous, source, target, extract):
    require(sha(baseline.read_bytes())==BASE_SHA,"Wrong V63 security baseline")
    require(sha(previous.read_bytes())==V66_SHA,"Wrong exact released V66")
    check_payload(baseline,previous,30066)
    with zipfile.ZipFile(baseline) as ref, zipfile.ZipFile(previous) as old:
        names=old.namelist()
        require(len(names)==len(set(names)),"Duplicate APK entries")
        require(not any(re.fullmatch(r"META-INF/[^/]+\\.(SF|RSA|DSA|EC)",p,re.I) for p in names),"Unexpected V1 signature")
        updated={"AndroidManifest.xml":patch_manifest(ref.read("AndroidManifest.xml"),30067,"3.0.67-bundled-dev",baseline_code=30063)}
        for path in FILES:
            name=PREFIX+path
            data=(source/path).read_bytes().replace(b'https://angsokhey11-cloud.github.io/',b'https://app.bigbrother.test/')
            require(name in names and data!=old.read(name),"Missing or unchanged UI file: "+path)
            updated[name]=data
        if mode=="build":
            with zipfile.ZipFile(target,"w",allowZip64=False) as out:
                for info in old.infolist():
                    out.writestr(copy.copy(info),updated.get(info.filename,old.read(info.filename)))
        with zipfile.ZipFile(target) as new:
            require(len(new.namelist())==len(set(new.namelist())) and set(new.namelist())==set(names),"Unexpected APK entry changes")
            actual={n for n in names if new.read(n)!=old.read(n)}
            require(actual==set(updated),"Unexpected V66 payload delta: "+str(actual))
            for name,data in updated.items():
                require(new.read(name)==data,"Unexpected updated asset: "+name)
            if extract:
                for path in FILES:
                    p=extract/path;p.parent.mkdir(parents=True,exist_ok=True);p.write_bytes(new.read(PREFIX+path))
        check_payload(baseline,target,30067)
        print("PASS V67: exactly five reviewed Stock-Flow UI assets and version-only manifest; V63 security baseline retained")
if __name__=="__main__":
    p=argparse.ArgumentParser()
    p.add_argument("mode",choices=["build","audit"])
    for name in ("baseline","previous","source","target"):p.add_argument(name,type=pathlib.Path)
    p.add_argument("--extract",type=pathlib.Path)
    a=p.parse_args();run(a.mode,a.baseline,a.previous,a.source,a.target,a.extract)
