# V91 web-only development update review
Owner requested PWA, Windows and native Android publication for cash shortage settlement.
Base: exact published 30090 SHA-256 2bd12ec977c8b3825e5f2d90ebfc8940c8e0fb12f58e6ea0d08bfc3e27b0321c.
Source changes reviewed from:
- daily cash collection c8f7e46bc6500f43c8e906453f81a60b1e2c5b0f → 53015bafd15011b6b166c2b563560c58a0579897
- admin work 4691b49369a5e051652cd78b2c099631db89eda8 → e31462eb2d9ea26e2fddaf46ff42f86ce8e00155
- staff relation f626f50fa381d836c8bc840f1dcc2488047c892b → 5507cc8d1e43a74440e3a616c0da7c532c762991
Three-way merged against the actual signed V90 assets. Native origin and vendor URLs preserved; unrelated older Admin Work review logic unchanged. Only cash shortage additions and related route and shell cache versions changed; existing invoice and stock assets untouched. Exact V90 before / V91 after SHA-256 pins reviewed locally. Patch passes local git apply validation and changed JS syntax checks. Native V70 baseline/permissions/signer/zipalign must pass CI. No changes to native bytecode, SDK, permissions, updater, signer, vendors, or application ID; only manifest version change and pinned web assets. Publishing requires separate exact signed build artifact verification. Real-device acceptance is still pending.
