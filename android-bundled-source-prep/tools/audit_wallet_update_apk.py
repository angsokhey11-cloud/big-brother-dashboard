"""Verify wallet-only release against exact published v3.0.35."""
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
required={"AndroidManifest.xml"} | {"assets/big-brother-ar/"+n for n in ("all-receivable-mobile.html","all-receivable-engine-mobile.html","ar-bank-wallet-picker-v1.js","ar-bank-assistant-v1.js","ar-multi-outlet-batch-bank-v1.js","index.html","your-receivable.html","receivable-customer-excel-v1.js","receivable-payment-ui-v1.js","sw.js")} | {"assets/big-brother-dashboard/"+n for n in ("mobile.js","mobile-main-menu-stockcontrol-v5.js","mobile.html","sw.js")}
allowed=required|{"META-INF/MANIFEST.MF","META-INF/BIGBROTH.SF","META-INF/BIGBROTH.RSA"}
print("Reviewed changes:",sorted(changed))
assert required <= changed <= allowed, "Unexpected or missing reviewed changes: "+str(sorted(changed-required))+" / "+str(sorted(required-changed))
assert not any(n.endswith((".dex",".so")) for n in changed), "Native executable changed"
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
    adapter=z.read("assets/big-brother-invoice-generator/supabase-adapter.js").decode()
    assert all(x in adapter for x in ("bbDefaultDirectSaleLocation","bbAuthorizedLocations","bb_sales_search_other_location_customers_v2","Batch location access denied"))
    native=z.read("assets/big-brother-invoice-generator/desktop-source-v20260924-invoiceseq1.html").decode()
    assert "window.BBARFileActionsV1.save(" in native and "window.BBARFileActionsV1.share(" in native
    for name in ("mobile.js","mobile-main-menu-stockcontrol-v5.js"):
        assert "all-receivable-mobile.html?embed=1&v=20261216-wallet-round3" in z.read("assets/big-brother-dashboard/"+name).decode()
    wallet=z.read("assets/big-brother-ar/ar-bank-wallet-picker-v1.js").decode()
    assert all(x in wallet for x in ("function walletQuote(","bbARWalletRate","d.exchangeRate=Number(rate)","roundingCandidate"))
    assert "ar-bank-wallet-picker-v1.js?v=20261214-wallet-round1" in z.read("assets/big-brother-ar/all-receivable-engine-mobile.html").decode()
print("PASS: exact v3.0.35 baseline, native code unchanged, same signer and permissions, prior invoice/auth guards preserved, wallet assets present")
