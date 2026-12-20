# BIG BROTHER — mandatory release-target reference

Owner instruction recorded 20-Dec-2026: When the owner says "Android", "mobile APK", "native Android", "mobile driver", or asks to bring approved PWA updates into the APK, the intended target is the **current bundled Android app**, NOT the retired remote Online WebView APK. Read this note before any mobile release work. Do not infer the target from the default branch.

## Active native Android (the default APK target)

- Repository: `angsokhey11-cloud/big-brother-dashboard`
- Source/release branch: `mobile-v2-development` (not `main`)
- Package ID: `com.bigbrother.online.bundleddev`
- Workflow: `.github/workflows/build-bundled-online-dev.yml`
- Existing build/source preparation: `android-bundled-source-prep/`
- Existing updater release tag/channel: `bundled-online-dev`
- Update metadata: `bb-mobile-update.json`
- Version family: `3.0.x-bundled-dev`, versionCode `30000 + GITHUB_RUN_NUMBER` in existing workflow. Last verified on 20-Dec-2026: v3.0.47 / 30047, workflow run 50090333452. Recheck live release before choosing a new baseline; this is historical, not a permanent current version.
- Architecture: locally bundled frontend rendered by the installed native app; no dependency on live GitHub Pages for UI at runtime. Backend connectivity and the existing signed update feed remain separate.
- Any change to bundled application code or UI requires a new versioned, signed native APK through the existing updater, even if the same change is already on PWA.

## Retired / separate Android targets — do not use by default

The dashboard `main` branch's `android-online-app/` (remote GitHub Pages WebView, package `com.bigbrother.online` or `com.bigbrother.online.stable`), `android-local-app/`, and `.github/workflows/build-big-brother-stable-android.yml` are NOT the current bundled development APK. A successful old APK build or a PWA cache refresh is not delivery of the bundled app. Do not change or publish those APKs unless the owner explicitly asks for that legacy/local target. Do not direct the owner to download a legacy APK or uninstall the installed bundled app.

## Windows and PWA

- Windows: `angsokhey11-cloud/big-brother-desktop`, pinned module sources in `config/modules.lock.json`; `main` build CI, `desktop-release` approved publication; Velopack `dev` channel, package `BigBrother.Desktop`. Preserve native desktop-only features.
- PWA: individual production web repositories and dashboard `main`. A PWA deployment is not an Android or Windows native release.

## Mandatory native release checklist

1. Confirm intended target using repository, branch, package ID, workflow, and updater channel **before editing**. For Android, read the workflow on `mobile-v2-development`, not the default branch. If the target cannot be verified, report the blocker; never substitute a different APK.
2. Inspect the current published update manifest, exact signed APK baseline and successful run. Use only approved accounting/UI source revisions; preserve native DEX, libraries, permissions, login/storage, local origin mapping and all unrelated modules. Use the existing scoped audit/build approach where applicable; do not rebuild from a stale prototype or revert to hosted UI.
3. Increase the application version/versionCode using the existing release convention. Retain package ID, permanent signing certificate, and in-place installation compatibility. Never expose signing secrets.
4. Run bundle regression tests, APK delta audit, signature/package/version verification and all required release gates. No bypass or downgrade. For the Android startup issue, distinguish actual native overlay handoff from a web boot card; avoid substituting a PWA loading page.
5. For an approved publish request use the existing bundled development publication workflow (including its explicit publish gate). Confirm the signed APK asset and the static update manifest refer to the same new version, file, size and SHA-256, and that the publish job succeeded. Do not announce the driver has arrived based on compilation alone.
6. Report separate PWA, Windows, and bundled Android states. If a build or publication is pending/failed, say so. Device acceptance is distinct from CI success.

No production data changes or app releases are authorized by this note itself.
