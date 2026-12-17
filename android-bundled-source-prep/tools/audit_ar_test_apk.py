"""Read-only comparison of test APK against audited release, no installation."""
import hashlib, sys, zipfile
from manifest_version_only import release_manifest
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
# Only the exact six reviewed invoice assets may change in addition to prior A/R changes.
paper_assets = {"assets/big-brother-invoice-generator/" + x for x in ("supabase-adapter.js", "mobile.html", "index.html")} | {"assets/invoice-history/" + x for x in ("legacy-google-v4.6.3.html", "supabase-history-adapter.js", "index.html")}
allowed |= paper_assets
assert paper_assets <= changed, "Missing paper-number update assets"
print("Changed APK entries:", sorted(changed))
assert changed <= allowed, "Unexpected APK entry changes: "+str(changed-allowed)
assert {"AndroidManifest.xml", "assets/big-brother-ar/ar-bank-wallet-picker-v1.js", "assets/big-brother-ar/all-receivable-engine-mobile.html", "assets/big-brother-dashboard/mobile.js"} <= changed, "Missing required update changes"
assert not any(x.endswith((".dex", ".so")) or x.startswith("assets/dexopt/") for x in changed)
with zipfile.ZipFile(sys.argv[1]) as old, zipfile.ZipFile(sys.argv[2]) as final:
    assert final.read("AndroidManifest.xml") == release_manifest(old.read("AndroidManifest.xml")), "Unexpected manifest bytes"
with zipfile.ZipFile(sys.argv[2]) as z:
    for name in ("mobile.js", "mobile-main-menu-stockcontrol-v5.js"):
        source = z.read("assets/big-brother-dashboard/" + name).decode()
        assert "all-receivable-mobile.html?embed=1&v=20261215-wallet-round2" in source
    assert "Invoice Date: ${formatReceivableInvoiceDate(currentInvoice.invoiceDate)}" in z.read("assets/big-brother-ar/legacy-google-v3.html").decode()
    invoice = z.read("assets/big-brother-invoice-generator/supabase-adapter.js").decode()
    history = z.read("assets/invoice-history/legacy-google-v4.6.3.html").decode()
    history_adapter = z.read("assets/invoice-history/supabase-history-adapter.js").decode()
    assert "const locked=false;" in invoice and "request===bbDirectSequenceRequest" in invoice
    assert "if (!document.getElementById('batchNumber')?.value) return '';" in invoice
    assert "bb_sales_check_invoice_customer" in invoice
    assert "invoiceNumberField.readOnly=false" in history and "invoiceId:currentEditInvoice.invoiceId" in history
    assert "uq_invoices_invoice_no_customer_id" in history_adapter
    for path in ("big-brother-invoice-generator/mobile.html", "invoice-history/index.html"):
        assert "20261217-paper-number1" in z.read("assets/"+path).decode()
print("PASS APK comparison: exact published native bytes, prior A/R and paper-number updates present")
