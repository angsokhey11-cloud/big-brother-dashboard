# Inventory V2 — staged production deployment (28-Dec-2026, Cambodia)

## Installed, not activated

- Administrator explicitly approved the disabled-only schema installation and no production restore. Supabase migration `inventory_v2_disabled_20261228` succeeded; one atomic transaction, 41 hash-pinned SQL files plus 46 private pre-install public/private RPC definitions, their MD5, owner and ACL. Reconstruct only offline with `python build-production-disabled-sql.py <new-file> --approved-disabled-only`. Installed SQL SHA-256: `e7c3cafab613e392a2499d63cb9ba477798fb8455e210823ccce8860b8b99afe`.
- The archive-only subtransaction was tested and rolled back on the isolated candidate. The 46 existing patched RPC owners and ACLs are unchanged; anon and authenticated have no V2 schema usage. The archive is code metadata, not a replacement for a database backup.
- Post-install control: enabled=false, cutover=null, snapshot_ref=null; events/pools/lots=0. Authorized read-only December daily/monthly COGS, income statement and Live Stock use legacy costing; adjustment snapshot returns cost version 1 and expiry adjustment disabled. January period also remains disabled before cutover.
- Latest confirmed daily physical backup: 28-Dec-2026 06:20:02 Cambodia. No production restore performed; actual recovery restore test still outstanding, no PITR. No live transaction or inventory value altered by migration.

## Web/PWA deployed

All nine GitHub Pages deployments succeeded. The 46-file overlay matches the exact rehearsed blobs; dashboard shell cache v215. The individual deployed commits:

- big-brother-cogs: `68a3b72820bad214e830226f70233447a28cd6dd`
- big-brother-dashboard: `17f7102065b8fd1030498b9bd9a5b5b3a25cf074`
- big-brother-invoice-generator: `d964df0100e056a8035bb65061e6024f7250f146`
- big-brother-invoice-reversal: `467845de16f37c433aba9c11df5b18aa6e3264f3`
- big-brother-report: `59d39ba71ddb2d361e7f3a7c9932b95cc69fae3c`
- big-brother-sales-support: `8a8661c7921f59ce748d99d9fd257b097a205890`
- big-brother-stock-allocation: `83cec25a7112e80032045dc3d2106eb291970b85`
- big-brother-stock-managemenet: `7e9c0c9cbf3a7f1649e6ed21d5bf467c6d1228f4`
- big-brother-stock-report: `c2952597706b77bdb1265a007d86161fbbefd194`

## Jan-01 activation

Do not automatically enable or seed. On 01-Jan-2027 Cambodia time, before the first new-period posting, pause all stock writers and offline queues, verify fresh backup and recorded opening fingerprint, then execute the existing guarded cutover described in RELEASE-CUTOVER.md. The later physical warehouse reconciliation is the administrator's work and is not a prerequisite for this recorded-register opening. The cutover command has a date guard, fingerprint/maintenance/client confirmations and rejects post-boundary V1 activity. Do not bypass it. No new client build is needed solely to activate the installed engine.

## Android development channel

- Signed v3.0.83 (versionCode 30083) built on the exact published V82 APK; 44 reviewed assets, manifest version only, immutable V70 native baseline, unchanged certificate/permission set, 43 script syntax checks and desktop/mobile synthetic UI regressions. Build run 52239287746; dedicated publish run 52239586680 passed prior voucher/bank/receipt smoke tests, downloaded and byte-compared the APK and feed. Existing development channel bundled-online-dev, no stable release.
- Published SHA-256 `efb1c7dad8c27ee5f7f0c9b5650fdab39b6b7e883adce5a23ae2f0b113473277`, size 12,900,339 bytes. Real device update and Play Protect acceptance must still be checked by the administrator.

## Windows development channel

- v0.3.92: Windows exact release main commit `a4e37b7442a6afcf41abb911c4f84ac40c7d4945`; build CI 52240393213 and release CI 52240799085 passed. 32 pinned modules plus the 44-file reviewed overlay; native-only edits preserved. Fixed validator UTF-8 handling and exact cache/pack-version guards, without bypassing tests. Existing app ID and Velopack dev channel unchanged.
- Published `desktop-dev-v0.3.92` prerelease with full and delta packages, Setup.exe, online setup and `releases.dev.json`; verified existing fast-discovery pointer on `desktop-update-feed`. Full package SHA-256 `ed47d3b421f186e0248d0fa22f48874d5607d089246a70c6e848671423630cc5`; delta 507,263 bytes. Real Windows installation and device acceptance still required before the cutover.

## Post-install security

Supabase migration history records `20261228062019` / `inventory_v2_disabled_20261228`. V2-specific security advisor findings are 27 informational RLS-enabled/no-policy notices, expected for internal inaccessible tables. No V2-specific warning/error in this check.
