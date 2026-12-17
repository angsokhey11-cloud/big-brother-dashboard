#!/usr/bin/env python3
"""Build a UI-only APK from the exact checksum-verified published native payload.
The normal Gradle build supplies reviewed UI assets. The published manifest is patched only in its two version fields.
Neither the compiled candidate's executable code nor its optimization profiles
are used. The result must be aligned, signed and independently audited again.
"""
import re
import subprocess
import sys
import zipfile
from manifest_version_only import release_manifest

baseline, candidate, output, aapt = sys.argv[1:5]
allowed = {"AndroidManifest.xml"} | {
    "assets/big-brother-dashboard/" + x for x in
    ("mobile.js", "mobile-main-menu-stockcontrol-v5.js", "mobile.html", "sw.js")
} | {
    "assets/big-brother-ar/" + x for x in
    ("all-receivable-mobile.html", "all-receivable-engine-mobile.html", "sw.js",
     "ar-bank-wallet-picker-v1.js", "ar-bank-assistant-v1.js", "ar-multi-outlet-batch-bank-v1.js",
     "index.html", "your-receivable.html", "receivable-customer-excel-v1.js", "receivable-payment-ui-v1.js")
} | {
    "assets/big-brother-invoice-generator/" + x for x in
    ("supabase-adapter.js", "mobile.html", "index.html")
} | {
    "assets/invoice-history/" + x for x in
    ("legacy-google-v4.6.3.html", "supabase-history-adapter.js", "index.html")
}

def manifest_contract(apk):
    tree = subprocess.check_output([aapt, "dump", "xmltree", apk, "AndroidManifest.xml"], text=True)
    # Version attributes are the only allowed manifest differences.
    lines = tree.splitlines()
    version = [line for line in lines if re.match(r"\s*A: android:version(?:Code|Name)\(", line)]
    assert len(version) == 2, "Expected exactly two version attributes"
    return [line for line in lines if line not in version]

with zipfile.ZipFile(baseline) as old, zipfile.ZipFile(candidate) as new:
    a, b = old.namelist(), new.namelist()
    assert len(a) == len(set(a)) and len(b) == len(set(b)), "Duplicate APK entries"
    assert set(a) == set(b), "Candidate adds or removes APK entries"
    assert not any(re.fullmatch(r"META-INF/[^/]+\.(?:SF|RSA|DSA|EC)", x, re.I) for x in a), "Unexpected legacy signature files"
    changed = {x for x in a if old.read(x) != new.read(x)}
    excluded = {"classes.dex", "assets/dexopt/baseline.prof"}
    assert changed <= allowed | excluded, "Unexpected candidate differences: " + str(changed - allowed - excluded)
    assert "AndroidManifest.xml" in changed, "Version did not advance"
    print("Approved UI and version entries:", sorted(changed & allowed))
    print("Retaining original native entries:", sorted(changed & excluded))
    with zipfile.ZipFile(output, "w", allowZip64=False) as out:
        for info in old.infolist():
            name = info.filename
            # Use published entry metadata and bytes for every unapproved file.
            data = release_manifest(old.read(name)) if name == "AndroidManifest.xml" else (new.read(name) if name in allowed else old.read(name))
            out.writestr(info, data)
assert manifest_contract(baseline) == manifest_contract(output), "Patched manifest differs beyond version attributes"
print("UI-only unsigned APK prepared; original manifest, native code and profiles preserved except version")
