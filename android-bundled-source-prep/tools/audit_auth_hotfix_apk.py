"""Verify auth-only update against the exact published 3.0.32 baseline."""
import hashlib, pathlib, re, subprocess, sys, zipfile
old,new,bt=sys.argv[1:4]
bt=pathlib.Path(bt)
def entries(path):
    with zipfile.ZipFile(path) as z:
        assert len(z.namelist())==len(set(z.namelist()))
        return {n:hashlib.sha256(z.read(n)).hexdigest() for n in z.namelist()}
a,b=map(entries,(old,new))
assert a.keys()==b.keys(), "APK entry set changed"
changed={n for n in a if a[n]!=b[n]}
required={"assets/big-brother-dashboard/"+n for n in ("mobile.js","mobile-user-overview.js","mobile.html","sw.js")} | {"assets/big-brother-invoice-generator/"+n for n in ("supabase-adapter.js","mobile.html","index.html")}
assert required <= changed <= required|{"AndroidManifest.xml","META-INF/MANIFEST.MF","META-INF/BIGBROTH.SF","META-INF/BIGBROTH.RSA"}, sorted(changed)
def tool(name,*args): return subprocess.check_output([str(bt/name),*args],text=True)
def sign(path): return set(re.findall(r"certificate SHA-256 digest:\s*([0-9a-fA-F]{64})",tool("apksigner","verify","--print-certs",path)))
def perms(path): return set(re.findall(r"uses-permission(?:-sdk-23)?: name='([^']+)'",tool("aapt","dump","permissions",path)))
assert sign(old)==sign(new)=={"c27ddbafc45c108113e3401b64a603dd1f792fbfada8c53a355465c42643ce7c"}
assert perms(old)==perms(new)
assert "package: name='com.bigbrother.online.bundleddev'" in tool("aapt","dump","badging",new)
with zipfile.ZipFile(new) as z:
    for p in ("assets/big-brother-dashboard/mobile.js","assets/big-brother-invoice-generator/supabase-adapter.js"):
        s=z.read(p).decode()
        assert "BB_SUPABASE_DEV_SESSION_REFRESH_V1" in s and "BB_SUPABASE_DEV_SESSION_REFRESH_COOLDOWN_V1" in s
    assert "window.BBMobileRefreshSession(rejectedToken)" in z.read("assets/big-brother-dashboard/mobile-user-overview.js").decode()
print("PASS: only reviewed authentication assets changed; native code, package, signer and permissions retained")
