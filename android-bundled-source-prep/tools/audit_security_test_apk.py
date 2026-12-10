"""Review expected changes against a known published APK, not a malware scan."""
import hashlib, pathlib, re, subprocess, sys, zipfile
old,new,bt=sys.argv[1:4]
bt=pathlib.Path(bt)
def tool(name,*args):
    return subprocess.check_output([str(bt/name),*args],text=True)
def entries(p):
    with zipfile.ZipFile(p) as z:
        assert len(z.namelist())==len(set(z.namelist()))
        return {n:hashlib.sha256(z.read(n)).hexdigest() for n in z.namelist()}
a,b=map(entries,(old,new))
assert a.keys()==b.keys(),"APK entries added or removed"
changed={n for n in a if a[n]!=b[n]}
expected={"AndroidManifest.xml","classes.dex"}|{"assets/big-brother-dashboard/"+n for n in ("mobile.js","mobile-main-menu-stockcontrol-v5.js","mobile.html","sw.js")}|{"assets/big-brother-ar/"+n for n in ("all-receivable-mobile.html","all-receivable-engine-mobile.html","sw.js")}
# Auth-only web changes ported from the PWA, on top of the earlier reviewed baseline.
expected |= {"assets/big-brother-dashboard/mobile-user-overview.js",
             "assets/big-brother-invoice-generator/supabase-adapter.js",
             "assets/big-brother-invoice-generator/mobile.html",
             "assets/big-brother-invoice-generator/index.html"}
expected |= {"assets/big-brother-invoice-generator/desktop-invoice-range-v1.js",
             "assets/big-brother-invoice-generator/telegram-invoice-share-v1.js"}
print("Reviewed changed entries:",sorted(changed))
# AGP compileReleaseArtProfile regenerates the ART baseline profile when
# compiled Java changes. It is not executable code. Permit this specific
# generated entry only, validate its format, and retain all other checks.
profile="assets/dexopt/baseline.prof"
assert expected <= changed <= expected|{profile},"Unexpected binary changes or missing reviewed changes"
if profile in changed:
    with zipfile.ZipFile(old) as z1, zipfile.ZipFile(new) as z2:
        p1,p2=z1.read(profile),z2.read(profile)
        assert len(p1)>8 and len(p2)>8
        assert p1[:4]==p2[:4]==b"pro\x00", "Invalid ART profile magic"
        assert p1[4:8]==p2[4:8], "Unexpected ART profile format change"
        print("Reviewed regenerated ART baseline profile:",len(p1),"->",len(p2),"bytes")

def signer(p):
    out=tool("apksigner","verify","--verbose","--print-certs",p)
    return set(re.findall(r"certificate SHA-256 digest:\s*([0-9a-fA-F]{64})",out))
assert signer(old)==signer(new)=={"c27ddbafc45c108113e3401b64a603dd1f792fbfada8c53a355465c42643ce7c"},"Signing certificate mismatch"
def permissions(p):
    out=tool("aapt","dump","permissions",p)
    return set(re.findall(r"uses-permission(?:-sdk-23)?: name='([^']+)'",out))
before,after=map(permissions,(old,new))
assert before-after=={"android.permission.READ_CONTACTS","android.permission.BLUETOOTH_CONNECT"},"Incorrect removed permissions"
assert not after-before,"New permissions"
assert "android.permission.REQUEST_INSTALL_PACKAGES" in after
assert "package: name='com.bigbrother.online.bundleddev'" in tool("aapt","dump","badging",new)
with zipfile.ZipFile(new) as z:
    for n in ("mobile.js","mobile-main-menu-stockcontrol-v5.js"):
        assert "all-receivable-mobile.html?embed=1&v=20261209-receive-invoice-date2" in z.read("assets/big-brother-dashboard/"+n).decode()
    assert "Invoice Date: ${formatReceivableInvoiceDate(currentInvoice.invoiceDate)}" in z.read("assets/big-brother-ar/legacy-google-v3.html").decode()
print("PASS reviewed security changes, same signer, only two removed permissions, invoice-date routes intact")
