# Accounting-date transition candidate (rehearsal only)

Install on the disposable, reconstructed Supabase rehearsal database in this order, after the December baseline and `month-beginning-stock.sql`:
1. `follow-up/recorded-transition.sql`
2. `follow-up/historical-cogs-baseline.sql`
3. `follow-up/historical-batch-policy.sql`

These files are **not** the hash-pinned December installation and are not a production activation migration. The existing pre-period activation guard remains strict unless an exact, immutable, freshly matched transition archive exists. Only the explicitly supported legacy movement shapes are admitted. Capture and seed must be one transaction under the full writer lock; do not commit a capture alone. The current register is the adopted seed, not a fabricated midnight balance. All original stock rows remain unchanged. The January opening calculation subtracts the signed, already-booked legacy activity and all subsequent canonical events by business date, avoiding replay of physical stock.

The historical policy requires a separate verified immutable COGS baseline (daily, monthly, and monthly daily allocation) and explicit approval after the disabled approved opening is seeded. The historical writer exception is restricted to new invoices against existing open batches, and respects an explicit lock. Direct sales, historical edits and other old-date movement types are not unlocked by this candidate. Historical COGS uses the captured original methods plus only new linked canonical sale cost. The legacy report's detailed diagnostic fields are not captured in the simplified combined report; its historical diagnostic status is therefore marked for review. Income statement needs end-to-end client validation.

Month-start quantities and booked values from the V2 boundary onward are computed dynamically, not stored as new stock movements. For earlier months, `historical_opening_adjustment` exposes exact signed V2 changes before a requested boundary; it does not fabricate a reconciled earlier stock baseline. The legacy pre-boundary category quantities and values require reconciliation before a complete historic opening report is released. Preserve existing historic reports and evidence.

Rehearsals (all roll back):
- `tests/recorded-transition-rehearsal.sql`: actual old supplier sample, exchange, exact archive fingerprint, stale rejection, current seed, month opening and same-month V2 receipt.
- `tests/historical-cogs-baseline-rehearsal.sql`: actual legacy invoice, simultaneous preservation of old daily and monthly methods, exact baseline fingerprint and permission checks.
- `tests/historical-batch-policy-rehearsal.sql`: old batch sale using the actual permission-checked public RPC, original historical COGS plus new cost, strict month boundary (January, February, March), explicit lock and direct-sale denial. No production user data in fixtures.

Existing 13 rollback suites were rerun successfully with these candidates installed, before the final narrow manual-lock/diagnostic adjustment; the historical policy fixture was rerun after that adjustment. Retest all release clients, restore coverage and real current source definitions before production. The Supabase branch migration status is not repaired by these rehearsal tests; never merge/reset it or run external jobs from a physical production clone.

Still required: production recovery verification; fresh current opening approval, transition and COGS fingerprints under maintenance; full production schema/hash parity; combined report UI and permission checks; existing native and PWA release/upgrade verification; final atomic guarded production cutover. Historical report data-quality details and older opening reconciliation limitations must be explicitly reviewed. No production activation or app release is authorized by this candidate alone.
