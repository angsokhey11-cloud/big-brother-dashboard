# Accounting-date beginning stock candidate

This changeset is rehearsal-only. No production activation, client release, or historical rewrite is included.

`follow-up/month-beginning-stock.sql` adds a private, read-only month-start calculation. It reverses all canonical events and inventory portions of purchase-cost corrections with a business date on/after the boundary from the current register. It includes warehouse, pending batches and damaged/held stock; it does not create monthly stock movements. A late posting dated before the boundary remains in the opening stock result. A posting dated on the boundary or later cannot change that opening result. This is a quantity and posted carrying-value report, not a retrospective re-costing of immutable sale events.

The calculation supports months on/after an active V2 cutover. A historical pre-cutover late sale is currently rejected by the installed period lock. Supporting those sales requires an audited cross-boundary opening adjustment and historical COGS routing rather than removing the guard.

Run `tests/month-beginning-stock-rehearsal.sql` only on the isolated, empty Supabase rehearsal schema; all fixtures roll back. The existing reversal rehearsal fixture is fixed to choose a cutover that covers its prior-day invoice when the current day is the first of a month. The tests do not change production.

## Remaining release gates

- The original cutover requires a frozen register **before** the first V1 posting in the new accounting period. The real boundary is already past that first posting. Do not bypass the guard or seed a current balance as a month-start balance.
- Prepare an audited bridge that reconstructs the opening as of the chosen business boundary, migrates/replays post-boundary movements without duplicate quantity, obligations, expiry, or financial events, and supports authorized pre-cutover batch sales with explicit historical basis. Reconcile both opening and current register, and historical COGS.
- Refresh the isolated schema against the latest production RPC definitions without copying customer data or enabling external jobs. Do not merge/reset the manually reconstructed branch or replay incomplete legacy migrations. See RELEASE-CUTOVER.md for the existing maintenance, verified-backup and client gates.
- Expose the read model through the existing permission-checked report route and validate current PWA/Windows/Android compatibility before production. Keep the native review release unpublished.

The follow-up SQL is deliberately outside the existing 41-file install manifest, which reconstructs the already-installed December baseline. `diagnostics/month-opening-quantity-preview.sql` is a read-only quantity diagnostic; it is not authority to bypass the cutover checks.
