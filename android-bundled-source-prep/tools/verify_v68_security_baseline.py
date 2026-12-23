"""Fail-closed V68 native/security asset guard for future scoped web-only APK updates."""
import argparse, hashlib, json, pathlib, re, subprocess, zipfile
from manifest_version_only import patch_manifest
BASE_SHA = "aaea6edef7ddd8265ef61cadf0e0e57bc0dc3b5e0d9325b52a289fc46aeb7552"
CERT_SHA = "c27ddbafc45c108113e3401b64a603dd1f792fbfada8c53a355465c42643ce7c"
VENDOR = "assets/big-brother-dashboard/security-vendor/"
def sha(data):
    return hashlib.sha256(data).hexdigest()
def require(condition, message):
    if not condition:
        raise ValueError(message)
def entries(path):
    with zipfile.ZipFile(path) as z:
        require(len(z.namelist())==len(set(z.namelist())), "Duplicate APK entry")
        require(z.testzip() is None, "Corrupt APK")
        return {n:z.read(n) for n in z.namelist() if not n.endswith("/")}
def check_payload(baseline, candidate, code):
    require(sha(pathlib.Path(baseline).read_bytes())==BASE_SHA, "Not the verified V68 APK")
    original, updated = entries(baseline), entries(candidate)
    require(set(original)<=set(updated), "Existing V68 entries missing")
    immutable = lambda n: not n.startswith("assets/") or n.startswith(VENDOR) or n.startswith("assets/dexopt/")
    require({n for n in original if immutable(n)}=={n for n in updated if immutable(n)}, "Native or security vendor entry set changed")
    for name, data in original.items():
        if name=="AndroidManifest.xml":
            expected=data if code==30068 else patch_manifest(data,code,f"3.0.{code-30000}-bundled-dev",baseline_code=30068)
            require(updated[name]==expected, "Unexpected Android manifest change")
        elif immutable(name):
            require(updated[name]==data, "Protected entry changed: "+name)
    lock=json.loads(pathlib.Path(__file__).with_name("security-vendor-lock.json").read_text())
    for name,pin in lock.items():
        require(sha(updated[VENDOR+name])==pin["sha256"], "Security vendor digest mismatch: "+name)
        for url in pin.get("replaces",[pin["url"]]+pin.get("aliases",[])):
            for entry,data in updated.items():
                if entry.startswith("assets/") and not entry.startswith(VENDOR) and entry.endswith((".html",".js",".mjs",".css")):
                    require(url.encode() not in data, "Remote dependency restored: "+entry)
def verify_signed(apk, tools):
    tools=pathlib.Path(tools)
    result=subprocess.check_output([str(tools/"apksigner"),"verify","--print-certs",str(apk)],text=True)
    certs=re.findall(r"^Signer #\d+ certificate SHA-256 digest: ([0-9a-f]+)$",result,re.M)
    require(certs==[CERT_SHA],"Unexpected APK signer")
    subprocess.run([str(tools/"zipalign"),"-c","-P","16","4",str(apk)],check=True)
if __name__=="__main__":
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("baseline",type=pathlib.Path)
    p.add_argument("candidate",type=pathlib.Path)
    p.add_argument("version_code",type=int)
    p.add_argument("--build-tools",required=True,help="Android SDK build-tools directory; signed verification is mandatory")
    args=p.parse_args()
    require(30068<=args.version_code<30100,"Version outside reviewed manifest-patch range")
    check_payload(args.baseline,args.candidate,args.version_code)
    verify_signed(args.candidate,args.build_tools)
    print("PASS V68 security baseline: immutable native payload, vendor locks, manifest, signer and alignment")
