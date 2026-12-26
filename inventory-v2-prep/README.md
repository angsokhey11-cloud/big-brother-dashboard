# Unified inventory V2 — isolated preparation

**Do not deploy this candidate or activate it in production.** It is intentionally outside the existing migration paths and defines an isolated, disabled schema. The existing stock and financial engines remain the authors of record.

## Why a new version
Current daily COGS is based on sale movement snapshots, but monthly COGS is periodic purchased-only weighted average. Historical reports must retain their versions. After accountant approval, post-cutover reporting will use signed recorded COGS postings; monthly is the sum of daily by SKU (not simple average of averages). Net sale average is undefined when net quantity is not positive. All amounts are USD with six decimal precision in the accounting engine; display rounding is separate.

## Posting contract
- One company-wide GOOD cost pool per stock SKU; warehouse/batch quantities and expiry are separate. Damage gets a documented cost pool per damage event. Unknown expiry is explicitly recorded, not inferred.
- New incoming stock has explicit USD acquisition value. Free independent receipts have zero acquisition value; purchases include discount, FX, and promotional units based on existing purchase formula. Missing cost is an error, not zero.
- Sales and stock consumption take the current pool carrying amount proportionally; final unit takes the residual. Internal movement does not change quantity/value across the company. Sales reversals restore original recorded costs, including approved legacy remaining return basis, and cannot exceed original quantities.
- The engine records stock consumption expense candidates (staff allowance/write-off); the outer authorized transaction must create/link exactly one real accounting expense. Supplier return recovery and payable/bank impact remain in existing approved business RPCs. No duplicate expense posting.
- Idempotency is per immutable document line/expiry part event ID. A repeat with different data is rejected. All cost/physical changes and associated sale/expense postings must be in the same database transaction. Acquire SKU advisory locks in sorted order for multi-product transactions to avoid deadlocks.
- Business date is a reporting attribute; moving average order is posting order. Backdating within the open period requires approved policy; never recompute closed invoices. This candidate does not enforce the existing invoice date rules because the calling RPC must perform those checks.
- No app role can access this schema or function directly. Integration must retain active user, module, location, batch, stock tracked product, role and source permissions, and derive actor and source IDs from authenticated database records. Do not accept arbitrary actor or value from a client.

## Migration phases and hard gates
1. Re-run `reconcile.sql` in a consistent read-only snapshot. Correct batch transfer attribution for reports; do not rewrite historical transfer records. Disposition closed-batch residuals through approved accounting reconciliation.
2. Verify a physical expiry census for discrepant active scope/SKU balances. Preserve original expiry ledger; do not infer a date for unexplained quantities. Introduce opening lot rows at verified expiry or explicit unknown. Confirm damage-held, damaged, exchange, borrow obligations and warehouse locations.
3. Archive existing reporting outputs and cost bases (including official periodic monthly reports), and approve accounting policy and cutoff. Reconcile inventory valuation by SKU, including damage, to the accounting opening balance. Freeze purchase cost edits and other historical changes after period closure.
4. Implement and test the integration changes below in isolated database/repo builds. Reconcile parallel old and new path results; do not expect policies to produce identical future COGS.
5. Verify last-used clients, offline queue protocol and permissions before activation. Under maintenance, take a fresh consistent snapshot and store a checksum/approval reference. Seed GOOD pool and physical lots, exact damage-pool quantities/values and approved legacy reversal basis. Validate totals per product/scope and financial balances. Activation must be a separately reviewed atomic deployment with a server-side compatibility gate; no activation function is included here.
6. Cut over at an approved accounting period boundary. Verify both native feeds and real devices, and preserve an immutable pre-cutover snapshot and journal. Rollback before first new posting can disable the version; after new postings, never discard new financial history or blindly switch to obsolete bucket balances; reconcile and compensate with an approved recovery procedure.

## Remaining integration work
The core is **not wired to production RPCs**. The dependency audit found many writers. For each move, implement one adapter that resolves original cost, validates existing permission scope, and updates the compatibility projection without double posting. The following are not yet implemented:
- Purchase receipt/purchase editor, Received from Client, both invoice stock triggers, invoice edit, cancellation and reversal (including post-close and legacy sale link).
- Batch Stock, Back Sale, transfers, Batch Editor, carry-forwards, inventory adjustment and multi-SKU swaps; borrow clearance/recovery.
- Damage held/received and damage exchange across different SKUs, supplier recoveries, staff allowances and real expense posting.
- Integrate the internal FEFO planner, all sale/reversal expiry movements and manual expiry adjustment UI with existing authorized endpoints. Reconcile real snapshot, then use the staged internal opening loader (never enables the engine).
- COGS version-routing and monthly breakdown, financial statement and dashboard, reporting, bot/prefill adapters, all mobile/desktop controls, caches and offline compatibility, native builds.
- Cross-client concurrency and real full-schema end-to-end acceptance. The isolated tests verify the engine's core contract, not every existing business path.

## Tests
The branch-specific workflow runs PostgreSQL 16 using synthetic data only. It installs the disabled candidate, temporarily enables inside a rollback transaction, and tests moving average, free receipts, exact COGS, transfers, expiry date corrections, original cost reversal, damaged stock costing, allowance classification, insufficient quantities, duplicate requests, period lock, rounding residuals, private schema, opening quantity/value, FEFO, immutable history and daily/monthly reconciliation. A separate synthetic database runs simultaneous oversell and retry tests. It never connects to Supabase, deploys a PWA, or publishes a native update.
