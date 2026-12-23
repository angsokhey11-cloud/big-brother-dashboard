# BIG BROTHER Android security baseline — V3.0.63 (historical)

**Superseded for all new Android builds by [SECURITY-BASELINE-V68.md](SECURITY-BASELINE-V68.md).** Preserve this document and its original guard for historical V63–V67 assessment only. Future normal UI/accounting updates must use the V68 native baseline, retaining browser delivery.

**Status:** On 21-Dec-2026, Sokkhey Ang confirmed that the published V63 passed Google Play Protect on his phone. V59 had previously been accepted; V60, V61 and V62 were blocked. This is a user-reported device result, not a universal clearance or proof of which change fixed the warning.

## Immutable release reference
- Package: com.bigbrother.online.bundleddev
- Version: 30063 / 3.0.63-bundled-dev
- Released APK: https://github.com/angsokhey11-cloud/big-brother-dashboard/releases/download/bundled-online-dev/BIG-BROTHER-Online-Bundled-DEV-30063.apk
- APK SHA-256: 3fcfacf6a988b28938fabad3ff8bd60011abeb927e6cf143a8fb0fc53ab63627
- Signing certificate SHA-256: c27ddbafc45c108113e3401b64a603dd1f792fbfada8c53a355465c42643ce7c
- Source: 8ef734a2edc4d758ff57d0e4443ccb851ee67ce1
- Build: https://github.com/angsokhey11-cloud/big-brother-dashboard/actions/runs/50775526734
- Publication: https://github.com/angsokhey11-cloud/big-brother-dashboard/actions/runs/50776327116
- See SECURITY-REVIEW-V63.md for exact build changes.

## Mandatory rules for the next Android build
1. Use the authenticated V63 APK as the native/security baseline for scoped accounting/UI updates, not V59–V62 or the historical patch scripts. Maintain the exact application ID, signing certificate, trusted WebView origin and existing account state. Do not publish an older version or replace the original V63 APK.
2. Keep `REQUEST_INSTALL_PACKAGES` and unused `RECORD_AUDIO` removed; no in-app APK installer. Retain read-only update notifications. Future installation needs a separately approved delivery method. Google Play registration is not required by this baseline.
3. Preserve WebView Safe Browsing, disabled debugging, blocked cross-origin file access, HTTPS-only origin checks, and least-privilege camera, location and notification handling.
4. Preserve all eight integrity-locked local JavaScript libraries and SheetJS 0.20.3 (or deliberately reviewed security upgrades). Never silently reintroduce prior CDN script URLs or obsolete libraries. No blanket claim of dependency security: Telegram and Tesseract still require further review.
5. For normal web-only changes, run:
   `python3 android-bundled-source-prep/tools/verify_v63_security_baseline.py V63.apk signed-candidate.apk VERSION_CODE --build-tools "$ANDROID_HOME/build-tools/35.0.0"`
   This verifies exact baseline hash, native entries, manifest version-only delta, protected local dependencies, signing certificate and alignment. It rejects native/security changes and missing baseline assets.
6. Native/security or dependency changes require an explicit security review, source build, a revised audited baseline/guard, tests and user approval. The current guard intentionally fails closed for version codes >=30100 because the binary version string changes length; rework the version mechanism with review then.
7. Before publishing a new build, verify accounting regressions and normal Play Protect assessment on a test device. Do not bypass security warnings. A successful build or signature check is not a Play Protect clearance. If blocked, pause and investigate.
8. No auto-update feed mutation just from a source commit. Publish only a verified artifact with explicit authorization. Legacy build/publish workflow is retired on the development branch; use a new V63-based guarded workflow for future updates.

## V63 validation
Existing invoice/purchase functionality preserved. Mock invoice bootstrap, drag/reorder and date edit passed; SheetJS workbook regression, signed APK permission and payload audits passed. Camera, GPS, notifications and device upgrade compatibility need full ongoing device regression coverage. V63 passed Play Protect on the owner's device; exact causal change remains unknown.
