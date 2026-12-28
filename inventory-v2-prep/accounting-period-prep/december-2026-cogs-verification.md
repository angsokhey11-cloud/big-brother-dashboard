# December 2026 COGS correction – production verified 28-Dec-2026

Supabase migration `20261228113938 legacy_cogs_december_2026_approved_rates` succeeded. Admin approved 13 explicit SKU rates for December 2026. The signed stock-adjustment value correction is effective for legacy report periods beginning 01-Dec-2026 or later; the rate overrides apply to precisely December 2026 only. Older report periods retain their original formula. Standalone daily COGS continues to use original cost snapshots. No stock activity, receipt, invoice or inventory valuation records were edited. The V2 engine remains disabled.

Before/after at verification time:
- Monthly COGS before: USD 101487.55
- Monthly COGS after: USD 100982.43
- Live-data preview reduction: USD 505.11
- Monthly report daily breakdown total: USD 100982.43
- Income Statement COGS: USD 100982.43
- Data quality: no issues reported by the existing Monthly COGS validator.
- Stock activity count remained 13025; live stock quantity/value fingerprint unchanged.
- November report basis fingerprint unchanged.
- Internal function remains inaccessible to anon/authenticated.
- Rehearsal transaction rolled back: zero auth users, products and stock activity, original function restored.

## Approved rates
- CH-O220: USD 0.45
- CHM-220: USD 0.45
- CHP-220: USD 0.45
- CHS-220: USD 0.45
- CHT-220: USD 0.45
- KIR3-2L: USD 3.70
- KIRB-2L: USD 3.70
- CHM-M220: USD 0.45
- KIR0-830: USD 1.96
- KIR3-830: USD 1.96
- KIRP-Y135: USD 0.56
- KIRS-Y135: USD 0.56
- KIRV-Y135: USD 0.56

## Limitations and rollback
Original cost snapshots, legacy stock values, and any negative opening quantities have deliberately not been overwritten by rate approvals. The report exposes `approvedMonthlyCostRates` metadata; older clients continue to consume the existing cost fields. No application release is required for this database-backed report patch. The archived original SQL is available for reviewed rollback, but reverting it would restore the signed-adjustment bug. Do not interpret the rate adjustment as reconciliation of all historical inventory or as authorization to activate Inventory V2.
