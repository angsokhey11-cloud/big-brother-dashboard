# V3.0.63 security-assessment candidate

This branch is not a distribution approval. The public Android updater, PWA, Windows application and database are not modified.

- Baseline: exact published Android V3.0.62, SHA-256 045bbddf2ed46f5d3b21fc0eb40325ab39aafcb724b7d1a1df45a01d337e5acc. Verify the V62 invoice repair remains intact; no live PWA source is used.
- Compile a new native Android shell: remove APK installation and unused microphone permissions, deny audio capture, restrict local file URL access, enable WebView Safe Browsing, disable WebView debugging. Keep camera, GPS, network, notifications and file export.
- The version notification stays read-only and checks the existing GitHub catalog. In-app APK download/installation is disabled in this candidate; an approved update delivery decision is still needed. This is not a Google Play Store migration.
- Pin eight previously external JavaScript dependencies; upgrade SheetJS to 0.20.3 to address the two known older-version advisories. The integrity lock and spreadsheet round-trip check do not certify all dependencies. Telegram and Tesseract integrations still require review.
- Package name, WebView origin and signing certificate are preserved. Do not clear account state; rotate the static shell cache only. Verify all unchanged assets, generated ART profiles, package version, permission allowlist, absence of APK installer code, signature and native-library alignment.
- Signed artifact is for assessment only, not for staff distribution or bypassing Play Protect. Google clearance and real-device testing of upgrades, camera, GPS, notifications and exports remain required.
