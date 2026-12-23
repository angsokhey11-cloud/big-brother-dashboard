# BIG BROTHER Android security baseline — V3.0.68

**Status:** On 23-Dec-2026, the owner confirmed the exact V68 signed assessment passed security check. This is user-reported device evidence, not universal Play Protect clearance. V68 supersedes the V63 baseline for subsequent builds and preserves the approved browser delivery.

## Immutable release reference
- Package: com.bigbrother.online.bundleddev
- Version: 30068 / 3.0.68-bundled-dev
- Released APK: https://github.com/angsokhey11-cloud/big-brother-dashboard/releases/download/bundled-online-dev/BIG-BROTHER-Online-Bundled-DEV-30068.apk
- APK SHA-256: aaea6edef7ddd8265ef61cadf0e0e57bc0dc3b5e0d9325b52a289fc46aeb7552
- Signing certificate SHA-256: c27ddbafc45c108113e3401b64a603dd1f792fbfada8c53a355465c42643ce7c
- Source: d5b56ba2f93ef0bcff7cdc6a9408792bbbf7516f
- Build: https://github.com/angsokhey11-cloud/big-brother-dashboard/actions/runs/51247485297
- Publication: https://github.com/angsokhey11-cloud/big-brother-dashboard/actions/runs/51248581279
- See SECURITY-REVIEW-V68.md for exact build changes.

## Mandatory rules for the next Android build
1. Use the authenticated V68 APK as the native/security baseline for scoped accounting/UI updates, not V63–V67 or the historical patch scripts. Maintain the exact application ID, signing certificate, trusted WebView origin and existing account state. Do not publish an older version or replace the original V68 APK.
2. Keep `REQUEST_INSTALL_PACKAGES` and unused `RECORD_AUDIO` removed; no in-app APK installer. Retain the approved V68 automatic version check, native update prompt, delivery truck animation and user-tapped exact GitHub APK link in the external browser. No APK download or installation within BIG BROTHER itself. Normal Android installation and Play Protect stay intact. Any new delivery method must be separately approved.
3. Preserve WebView Safe Browsing, disabled debugging, blocked cross-origin file access, HTTPS-only origin checks, and least-privilege camera, location and notification handling.
4. Preserve all eight integrity-locked local JavaScript libraries and SheetJS 0.20.3 (or deliberately reviewed security upgrades). Never silently reintroduce prior CDN script URLs or obsolete libraries. No blanket claim of dependency security: Telegram and Tesseract still require further review.
5. For normal web-only changes, run:
   `python3 android-bundled-source-prep/tools/verify_v68_security_baseline.py V68.apk signed-candidate.apk VERSION_CODE --build-tools "$ANDROID_HOME/build-tools/35.0.0"`
   This verifies exact baseline hash, native entries, manifest version-only delta, protected local dependencies, signing certificate and alignment. It rejects native/security changes and missing baseline assets.
6. Native/security or dependency changes require an explicit security review, source build, a revised audited baseline/guard, tests and user approval. The current guard intentionally fails closed for version codes >=30100 because the binary version string changes length; rework the version mechanism with review then.
7. Before publishing a new build, verify accounting regressions and normal Play Protect assessment on a test device. Do not bypass security warnings. A successful build or signature check is not a Play Protect clearance. If blocked, pause and investigate.
8. No auto-update feed mutation just from a source commit. Publish only a verified artifact with explicit authorization. Legacy build/publish workflow is retired on the development branch; use a new V68-based guarded workflow for future updates.

## V68 validation
V68 source build successfully verified strict catalog tests and all V67 accounting asset bytes, unchanged V63 native source outside two updater files, unchanged permission and manifest identity except version, protected dependencies, signing certificate and alignment. The owner reported security check passed on the signed candidate. Authenticated accounting, browser handoff, upgrade, camera, GPS, notifications and file-export behavior require ongoing physical-device coverage. This evidence does not certify all devices or dependencies.
