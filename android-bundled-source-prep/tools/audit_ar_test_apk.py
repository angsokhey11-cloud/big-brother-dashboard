"""Read-only comparison of test APK against audited release, no installation."""
import hashlib, sys, zipfile
def contents(filename):
    with zipfile.ZipFile(filename) as z:
        names = z.namelist()
        assert len(names) == len(set(names)), "Duplicate ZIP entries"
        return {name: hashlib.sha256(z.read(name)).hexdigest() for name in names}
before, after = map(contents, sys.argv[1:3])
assert before.keys() == after.keys(), "Unexpected file additions or removals"
changed = {name for name in before if before[name] != after[name]}
allowed = {"AndroidManifest.xml"} | {
    "assets/big-brother-dashboard/" + x for x in
    ("mobile.js", "mobile-main-menu-stockcontrol-v5.js", "mobile.html", "sw.js")
} | {
    "assets/big-brother-ar/" + x for x in
    ("all-receivable-mobile.html", "all-receivable-engine-mobile.html", "sw.js",
     "ar-bank-wallet-picker-v1.js", "ar-bank-assistant-v1.js", "ar-multi-outlet-batch-bank-v1.js",
     "index.html", "your-receivable.html", "receivable-customer-excel-v1.js", "receivable-payment-ui-v1.js")
}
print("Changed APK entries:", sorted(changed))
assert changed <= allowed, "Unexpected APK entry changes: "+str(changed-allowed)
assert {"AndroidManifest.xml", "assets/big-brother-ar/ar-bank-wallet-picker-v1.js", "assets/big-brother-ar/all-receivable-engine-mobile.html", "assets/big-brother-dashboard/mobile.js"} <= changed, "Missing required update changes"
assert not any(x.endswith((".dex", ".so")) for x in changed)
with zipfile.ZipFile(sys.argv[2]) as z:
    for name in ("mobile.js", "mobile-main-menu-stockcontrol-v5.js"):
        source = z.read("assets/big-brother-dashboard/" + name).decode()
        assert "all-receivable-mobile.html?embed=1&v=20261215-wallet-round2" in source
    assert "Invoice Date: ${formatReceivableInvoiceDate(currentInvoice.invoiceDate)}" in z.read("assets/big-brother-ar/legacy-google-v3.html").decode()
print("PASS APK comparison: no native executable changes, updated A/R routes present")
