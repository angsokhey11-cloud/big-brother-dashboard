# BIG BROTHER Android V3.0.68 immutable native security baseline

Owner approved adoption on 24-Dec-2026; see BASELINE-APPROVAL-V68.md. V68 is the published, owner-confirmed normal Play Protect assessment described in SECURITY-REVIEW-V68.md and the exact publication workflow. This is a device-specific result and not a universal Play Protect guarantee.

- Package: com.bigbrother.online.bundleddev
- Version: 30068 / 3.0.68-bundled-dev
- Channel: bundled-online-dev
- APK: BIG-BROTHER-Online-Bundled-DEV-30068.apk
- APK SHA-256: aaea6edef7ddd8265ef61cadf0e0e57bc0dc3b5e0d9325b52a289fc46aeb7552
- Signing certificate SHA-256: c27ddbafc45c108113e3401b64a603dd1f792fbfada8c53a355465c42643ce7c
- Signed assessment source: d5b56ba2f93ef0bcff7cdc6a9408792bbbf7516f
- Assessment run: 51247485297, artifact 17626778965
- Publication source: f7de578ef2f56948f7c162c127dc02858ee23d1e

V68's explicitly reviewed change restores the browser-delivery update notice and truck. It has no in-app APK downloader/installer, REQUEST_INSTALL_PACKAGES, or unused RECORD_AUDIO permission. Android/browser security prompts and normal Play Protect remain required. All WebView permissions and security vendor protections remain as reviewed for V63; the V63 guard and security document are not modified.

For web-only successors, verify the exact V68 APK hash, manifest version-only patch, immutable native/resource/optimization entries, existing security-vendor hashes, absence of restored obsolete remote URLs, original signer and alignment with tools/verify_v68_security_baseline.py. Each scoped update must additionally prove an exact approved asset delta; no other payload entries may change. Native or dependency security changes still need separate review and approval. For strictly scoped web-only UI releases, the owner authorized direct publication on request after all automated regression, exact asset-delta, immutable baseline, signature and alignment checks pass. A separate owner manual APK test is no longer a release prerequisite for this limited scope. For native, permission, updater, signing, dependency or security-sensitive changes, require normal Play Protect device assessment and explicit owner approval before publishing. Use the same development feed; Play Protect and normal Android/browser approval remain enabled. If any warning or failed check is known, stop and investigate. Never bypass a security warning. See RELEASE-POLICY-20261224.md.

## V69 A/R filter cleanup

Only ten named A/R UI assets and the version-only manifest may differ from V68. Source A/R commit is 3f02a90e88af8b44606918e54d41524bf7d755cc; per-asset original/new SHA-256 and source blob pins are recorded in tools/ar-filter-v69-pins.json. Preserve older mobile-specific adapter, bank assistant, local origin, offline policy, all other assets, native bytecode, account state, signing identity and updater. Run the same A/R regression test on the source and the actual extracted APK assets; verify final signed APK exact delta again. No feed change in assessment.
