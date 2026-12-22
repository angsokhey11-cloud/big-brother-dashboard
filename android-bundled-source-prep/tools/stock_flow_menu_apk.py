"""V66 Stock-Flow candidate, built from the exact accepted V63 security APK."""
import argparse, copy, hashlib, json, pathlib, re, subprocess, zipfile
from manifest_version_only import patch_manifest
from verify_v63_security_baseline import BASE_SHA, check_payload, require, sha

PACKAGE="com.bigbrother.online.bundleddev"
PREFIX="assets/big-brother-invoice-generator/"
BASE_ASSETS={
 "index.html":"796ccaeb234cf7794b1061fc194b3134135c809fc2b24bc88b70a6ce28dd613a",
 "mobile.html":"b60da9de64c1f4a13bfc6cece2931a6ab604342c200f24b7d290080cb8f299ff",
 "invoice-bank-currency-equivalent-v1.js":"e2f2452965b2d1a19cb0726196eb5263d3e36fc7b7a55781cb64f5450e802f36"
}
APPROVED_SHA="0ef4276dd17a88a2d81877fc4787ea07f6bc304d6821d2c242293825a6de55ab"
NATIVE_SHA="534e3a162e652ddf237d31beb6a1bbc6fc3724d74c426bc6638c10ac58579c43"
PWA_GUARD=b" if(window.BBInvoiceAppliedMultiBank?.()){panel.style.display='none';return;}\n"
OLD=b"invoice-bank-currency-equivalent-v1.js?v=20261217-payment-balance1"
NEW=b"invoice-bank-currency-equivalent-v1.js?v=20261222-matching-rate1"

def changes(old, approved):
    require(sha(approved)==APPROVED_SHA,"Unexpected approved invoice source")
    require(approved.count(PWA_GUARD)==1,"Unexpected PWA-specific guard")
    # Preserve V63's existing native wallet behavior. The PWA-only guard was
    # already absent from V63; only the newly approved matching-rate change is added.
    native=approved.replace(PWA_GUARD,b"",1)
    require(sha(native)==NATIVE_SHA,"Unexpected native source")
    result={"AndroidManifest.xml":patch_manifest(old.read("AndroidManifest.xml"),30066,"3.0.66-bundled-dev",baseline_code=30063)}
    for filename, expected in BASE_ASSETS.items():
        name=PREFIX+filename
        data=old.read(name)
        require(sha(data)==expected,"Unexpected V63 asset: "+name)
        if filename.endswith(".html"):
            require(data.count(OLD)==1,"Unexpected matching-rate loader marker: "+name)
            updated=data.replace(OLD,NEW,1)
        else:
            updated=native
        result[name]=updated
    stock=pathlib.Path(__import__('os').environ['RUNNER_TEMP'])/'stock-source'
    for path in ["index.html","mobile.html","legacy-google-v3.html","desktop-keyin-parity-v1.js","batch-v2-stock-guard.js","batch-existing-rollover-keyin-v1.js","damaged-clearance-keyin.js","stock-flow.js"]:
        name="assets/big-brother-stock-managemenet/"+path
        data=(stock/path).read_bytes().replace(b'https://angsokhey11-cloud.github.io/',b'https://app.bigbrother.test/')
        result[name]=data
    for path in ['mobile.js','mobile-main-menu-stockcontrol-v5.js','mobile-function-icons-v1.js','legacy-dashboard-v3.40.html','mobile-main-menu-v3.js','mobile-sales-support-home.js','admin-mobile.html']:
        name='assets/big-brother-dashboard/'+path
        result[name]=old.read(name).decode().replace('Stock In / Out','Stock-Flow').replace('⌨️ Stock In-Out (Keyin)','⇄ Stock-Flow').replace("'stock-keyin':'package'","'stock-keyin':'arrow-left-right'").replace("stock-keyin|Stock|📦|Stock-Flow","stock-keyin|Stock|⇄|Stock-Flow").replace("'stock-keyin':['Stock','📦','Stock-Flow']","'stock-keyin':['Stock','⇄','Stock-Flow']").encode()
    return result

def run(mode, baseline, approved, target, extracted):
    require(sha(baseline.read_bytes())==BASE_SHA,"Wrong security baseline")
    with zipfile.ZipFile(baseline) as old:
        names=old.namelist()
        require(len(names)==len(set(names)),"Duplicate baseline entries")
        require(not any(re.fullmatch(r"META-INF/[^/]+\.(SF|RSA|DSA|EC)",p,re.I) for p in names),"Unexpected V1 APK signature")
        updated=changes(old,approved.read_bytes())
        if mode=="build":
            with zipfile.ZipFile(target,"w",allowZip64=False) as out:
                for info in old.infolist():
                    out.writestr(copy.copy(info),updated.get(info.filename,old.read(info.filename)))
                for name in set(updated)-set(names):
                    out.writestr(name,updated[name],compress_type=zipfile.ZIP_DEFLATED)
        with zipfile.ZipFile(target) as new:
            require(len(new.namelist())==len(set(new.namelist())) and set(new.namelist())==(set(names)|set(updated)),"APK entries changed")
            actual={n for n in new.namelist() if n not in names or new.read(n)!=old.read(n)}
            require(actual==set(updated),"Unexpected payload delta: "+str(actual))
            for name,data in updated.items():
                require(new.read(name)==data,"Unexpected updated file: "+name)
            for path in ["mobile.js","mobile-main-menu-stockcontrol-v5.js","mobile-main-menu-v3.js","mobile-sales-support-home.js","admin-mobile.html"]:
                data=new.read("assets/big-brother-dashboard/"+path)
                require(b"Stock In / Out" not in data and b"Stock-Flow" in data,"Incorrect native menu label: "+path)
            if extracted:
                for name in names:
                    if name.startswith(PREFIX) and not name.endswith("/"):
                        p=extracted/name.removeprefix(PREFIX);p.parent.mkdir(parents=True,exist_ok=True)
                        p.write_bytes(new.read(name))
        check_payload(baseline,target,30066)
        print("PASS exact Stock-Flow delta and all V63 immutable payload/vendor guards")

if __name__=="__main__":
    p=argparse.ArgumentParser();p.add_argument("mode",choices=["build","audit"]);p.add_argument("baseline",type=pathlib.Path);p.add_argument("approved",type=pathlib.Path);p.add_argument("target",type=pathlib.Path);p.add_argument("--extract",type=pathlib.Path);a=p.parse_args()
    run(a.mode,a.baseline,a.approved,a.target,a.extract)
