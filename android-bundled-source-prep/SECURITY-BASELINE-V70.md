# BIG BROTHER Android V3.0.70 immutable native security baseline

On 24-Dec-2026 the owner requested the restored native in-app download/installation experience, explicitly approved the V70 assessment, installed the exact signed review APK, and reported "yes sir and good new is V70 pass" in response to the normal Play Protect device check. This is an owner-reported device result; it is not a universal guarantee. Publication is authorized for the identical signed artifact, not a rebuild. The restored downloader will operate for subsequent updates. An end-to-end newer-version download from V70 has not yet been observed on-device because the public feed was still V69 at the time of this check.

- Package: com.bigbrother.online.bundleddev
- Version: 30070 / 3.0.70-bundled-dev
- Channel: bundled-online-dev
- APK: BIG-BROTHER-Online-Bundled-DEV-30070.apk
- APK SHA-256: ab364e58ce75d01b97693fd229c20d6637eda82948938b0bb277472b0ec3bb4c
- Signing certificate SHA-256: c27ddbafc45c108113e3401b64a603dd1f792fbfada8c53a355465c42643ce7c
- Signed assessment source: 6c5b1b278c019ad665f77843dcfb6b9418871e99
- Successful assessment run: 51528510200, artifact 17743788660 (ZIP SHA-256 17cea851be676ddc25ea96c403192de0a583a253135bf178fb8c5babed3f73d3)
- Publication workflow: .github/workflows/publish-v70-development-update.yml (downloads, verifies, publishes exact candidate; verifies released feed)

V70 preserves all V69 accounting assets and all hardened V63 native features except the specifically reviewed in-app updater change, sole addition of REQUEST_INSTALL_PACKAGES, scoped private APK cache/FileProvider path, and version metadata. RECORD_AUDIO and other removed permissions remain absent. No silent installation or automatic installer launch: only explicit normal Android permission and installation approval after exact size, digest, package, strictly newer version and pinned signer checks. Normal Play Protect stays enabled. See SECURITY-REVIEW-V70.md for complete scope and automated checks. Prior V63/V68 security guards remain unchanged.

For future strictly scoped web-only updates, use the exact authenticated V70 release as immutable native reference; use the latest approved/released accounting assets so intervening web changes are retained. Verify the final signed APK using tools/verify_v70_security_baseline.py with the cumulative reviewed asset delta from V70 (JSON object mapping each changed asset path to {before: SHA-256 or null for a new asset, after: SHA-256}). No other payload entries may change except exact version metadata. The reviewed manifest patch version range ends before 30100; a version-format change requires separate review. Regression checks and the guard must pass. On explicit publication request, publish directly to the existing bundled-online-dev feed without an additional manual test of strictly web-only changes. Retain normal Android installer approval and Play Protect. Native, permission, updater, signing, security-sensitive or dependency changes require separate explicit approval, security review and normal device assessment. Known warnings or failed checks block publication; never bypass them. Existing V63 and V68 baseline guards and historical statements are retained.
