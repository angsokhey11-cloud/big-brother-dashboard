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
2. Use the approved recorded-register opening workflow. Preserve original expiry evidence; do not infer dates for unexplained quantities. Introduce opening lot rows at verified expiry or explicit Unknown. Confirm held damage, damaged inventory, exchange, loan obligations and warehouse locations. Physical reconciliation can follow activation using the approved adjustment routes.
3. Archive existing reporting outputs and cost bases (including official periodic monthly reports), and approve accounting policy and cutoff. Reconcile inventory valuation by SKU, including damage, to the accounting opening balance. Freeze purchase cost edits and other historical changes after period closure.
4. Implement and test the integration changes below in isolated database/repo builds. Reconcile parallel old and new path results; do not expect policies to produce identical future COGS.
5. Verify last-used clients, offline queue protocol and permissions before activation. Under maintenance, take a fresh consistent snapshot and store a checksum/approval reference. Seed GOOD pool and physical lots, exact damage-pool quantities/values and approved legacy reversal basis. Validate totals per product/scope and financial balances. Use the separately reviewed guarded cutover generator and the release/maintenance procedure in RELEASE-CUTOVER.md.
6. Cut over at an approved accounting period boundary. Verify both native feeds and real devices, and preserve an immutable pre-cutover snapshot and journal. Rollback before first new posting can disable the version; after new postings, never discard new financial history or blindly switch to obsolete bucket balances; reconcile and compensate with an approved recovery procedure.

## Staged integration (not installed on production)
Install `core.sql`, `bridge.sql`, `extra.sql`, `reporting.sql` in that order, **only** in a test database with the legacy schema. The bridge attaches a private deferred trigger to actual `public.stock_activity`; it runs only when the V2 control row is enabled. It posts completed documents after their late expiry rows appear, keeps originals unchanged, and aborts unsupported or unbalanced movements atomically. It uses the existing writer's authorized actor and source identifiers, not a client-supplied cost.

- Purchase receiving, Received from Client, Direct/Batch Sale, returns and cancellation (including pre-cutover sale basis and post-close routing), Batch Stock, Back Sale, transfers and Batch Editor transfers are mapped. Dates follow explicit allocations; missing plans on known stock fail closed. Sale planning uses FEFO, unknown last; expired sale lots are excluded. Historical physical customer returns with no verified date are Unknown, while cancellation restores its original lot.
- Damage custody separates value into damage pools, including held-to-warehouse movement. A report missing a date cannot guess a dated stock lot; the reported-damage form needs a new explicit expiry capture before rollout.
- Staff allowance helpers post actual V2 expense value before the original authorized expense writer and require the one matching generated expense. Record exact carrying value, rounded booked USD, and rounding difference; no duplicate/cash source expense.
- `patch-legacy.sql` contains exact-source-hash-guarded patches for the four observed live RPC definitions (allowance expense, flow context, flow plan, flow save). The patch anchors were validated against the read-only live source. CI applies the exact source snapshots and executes the two gated read RPCs against synthetic role/location and stock tables; the two write RPC bodies still require the complete staging schema. It routes flow expiry planning to canonical lots, skips stale historic expiry sums only while V2 is enabled, and generates legacy split counters on the server for supported quantity-only flows. Existing client permissions are retained.
- `reporting.sql` separates historic daily recorded COGS and historic monthly periodic COGS from V2 posted cost, aggregates monthly from daily, and conserves precise value across stock scopes; still private and not connected to the existing public report RPCs. A monthly cutover must be on the first of a month.
- `frontend/unified-stock.mjs` and CSS are a responsive reusable quantity-only editor and payload contract, enabled only from the V2 server response; existing module pages have not yet mounted it. It sends qty and expiry parts and never a cost or cost-source split.

## Remaining integration / activation blockers
- Preserve real invoice/purchase edits with compensating events, rather than destructive legacy rewrites (currently deliberately rejected when V2 is enabled); complete standalone physical count gain/loss policy; validate the staged adjustment, borrow, damage clearance/write-off, replacement and supplier recovery RPC adapters in the full database and connect the real clients.
- Validate exact sale/return/damage cost and allocations against the complete Supabase schema including legacy security-definer call chains, rounding, concurrent multi-SKU documents, all alternative RPCs, physical report permission scopes and all bot/prefill paths. The bridge is a candidate and does not independently authenticate every legacy document writer. Do not grant direct stock write access or activate the bridge until all authorizing paths have been reviewed. Nonintegrated operations fail closed while active.
- Integrate the new quantity editor into actual stock-flow, allocation, invoice, reversal, batch and adjustment screens; replace historical report labeling only for V2 periods; route existing daily/monthly COGS, dashboard/income statement, live stock/damage and other reports via permission-checked public RPCs. Verify cache, offline client version gate, Windows and Android build/publish workflows.
- Reconcile the real opening snapshot, remaining expiry and closed-batch exceptions, damage and borrow obligations, legacy remaining reversal basis, valuation and accounting policy. Test final immutable cutover and recovery procedure. No production activation or publishing.

## Tests
The branch-specific workflow runs PostgreSQL 16 using synthetic data only. Core tests include moving average, free receipts, exact COGS, transfers, expiry corrections, original cost reversal, damage costing, allowance classification, period lock, rounding residuals, private schema, opening quantity/value, FEFO and immutable history. A separate synthetic database runs simultaneous oversell and retry tests. Bridge tests use a synthetic excerpt of the real table shapes, execute deferred postings and report routing inside rollback transactions, and verify no fixture data or enabled gate remains. The frontend contract test verifies quantity/expiry validation and absence of a client cost-source split. Separate concurrent legacy-document tests verify entire losing invoice/stock/cost transactions roll back and an unsupported movement cannot commit an accompanying expense. Exact-source patch tests apply the four captured function definitions and verify disabled and active read RPC behavior. These are not full staging integration or real device tests. CI never connects to Supabase, deploys a PWA, or publishes a native update.

### Advanced inventory accounting preparation
Install `advanced.sql` after `reporting.sql` in the isolated database. The observed live functions were inspected read-only: `bb_stock_save_adjustment` (equal-quantity stock swap with rounded purchased-only cost), `bb_stock_clear_damaged_v2` (classifies clearance, allocates original damage and creates exchange/recovery records), `bb_stock_damage_post_inventory_writeoff` (separate POSTED noncash operating expense), `bb_stock_receive_damage_exchange` (actual replacement SKU), `bb_stock_save_customer_borrow` and `bb_stock_clear_customer_borrow` (original cost-basis snapshot, zero-cost legacy return). The new private routines preserve these distinctions:
- Many-to-many swaps remove current carrying cost by SKU and allocate that exact total over received quantities with cumulative rounding. Explicit expiry required; rollback on insufficient source. Not a physical count gain/loss.
- Damage clearance transfers physical carrying value into a separate nonphysical obligation; replacement receives original claim cost, not the replacement SKU's current average. Partial settlements consume the exact remaining claim amount. Actual replacement date is mandatory.
- The writeoff verifier links existing legacy writeoff register and exactly one POSTED noncash expense (or no expense for a zero booked amount), retaining precise carrying versus rounded booked cost. It does not generate another expense.
- Borrow obligations have their own original documented acquisition value and remaining units. Returning stock consumes its current carrying amount; the difference is explicitly retained, outside sale COGS. The user confirmed the current-average-cost borrowing basis and a separate Stock Settlement operating gain/loss line; staged reporting integration is described below. No automatic financial journal is generated.
- Private access, period gate, immutable source events/obligations/settlements, exact retry and bounded partial settlement. These are private primitives used by the staged legacy adapters described below, not production-installed routines. Existing obligation seeding, finance journal posting, full permissions and expiry-plan integration remain cutover gates. Standalone physical count gains/losses remain unsupported pending accounting policy.
- Synthetic rollback tests in `tests/advanced-test.sql` cover conservation, residuals, cross-SKU replacement, writeoff verification, borrowing variance, retry, over-clearance, partial failure and private access. The live database and existing client feeds are untouched.

### Stock adjustment integration candidate
The actual legacy `bb_stock_save_adjustment(jsonb)` definition is preserved in `tests/snapshot-adjustment.sql`. `patch-swap.sql` uses its exact catalog MD5 to install the active-only route via `swap-adapter.sql`; existing role, route, location, staff and reason validation remain in the original RPC. The adapter checks the actual tracked products, four-decimal legacy quantity precision, explicit per-line expiry allocations, and the sum of technical purchased/free quantities against canonical lots. It records mapped legacy stock rows with balanced cent-rounded snapshots and exact six-decimal V2 carrying values. Existing requests retain the old behavior while disabled; active retries verify actor and exact payload. No new publicly exposed RPC. The candidate test executes the actual patched RPC against the isolated schema, not the production Supabase database. The actual adjustment UI must send expiryParts and a fresh request ID, and full-schema triggers/audits and compatibility reports still need acceptance testing.

### Damage-clearance and exchange RPC integration candidate
`damage-adapter.sql` maps completed, canonical STOCK_DAMAGE receipt-group events to their original legacy receipt rows. Explicit row expiry has priority; undated technical split rows are attributed only to the documented remaining group dates. Clearance requires an explicit quantity/expiry plan at the authorized damaged warehouse; it creates already-classified legacy stock rows, records the original receipt allocation and exact V2 claim together, and creates the original supplier/exchange register without recalculating from current cost. No destructive stock updates. Historical receipt attribution and unresolved pre-cutover obligations still require approved opening reconciliation; no dates or values are fabricated.

`patch-damage.sql` checks the exact observed hashes of `bb_stock_clear_damaged_v2`, `bb_stock_damage_post_inventory_writeoff` and `bb_stock_damage_post_zero_writeoff_v1`. The original admin-only monetary write-off writer is retained: validate the exact claim and cent-rounded expense first, then verify the same actual posted register/expense atomically. A genuinely zero booked value does not create a monetary expense. `exchange-adapter.sql` / `patch-exchange.sql` preserve the authorized exchange writer's existing same-product-group validation, and consume the original claim across partial, multi-date replacements at its original exact basis. Legacy exchange header value stays unchanged; cent residual goes to the final receipt. Flow routing retains generated supplier document numbers and canonical expiry tracking, avoids late edits of mapped legacy rows, and rejects changed-payload retries. The actual source snapshots and synthetic rollback tests cover direct and stock-flow route behavior. The user-facing UI and full live database trigger acceptance remain unverified. Supplier recovery creation and payment settlement now have staged adapters; production still cannot activate until the remaining gates are addressed.


### Supplier return recovery settlement
`recovery-adapter.sql` and `patch-recovery.sql` preserve the original Expenses-edit accounting permission and actual append-only USD/KHR recovery payment register. The private verifier links each posted payment to the immutable V2 monetary claim, consumes exact carrying value proportionally to cumulative booked USD, records cent rounding separately, and requires a unique request ID with exact actor/payload retry protection. It neither writes a second payment nor derives sale COGS. Remaining monetary claim value is reported separately; outstanding physical claim units are not fractionally manufactured by cash settlements. A truly zero claim is marked settled without payment; a positive sub-cent claim that rounds to zero is rejected until an approved rounding disposition exists. Historical partially paid claims require explicit opening reconciliation. The UI must generate and reuse a payment request ID before activation; consolidated financial report mapping remains pending.

### Borrowed-stock RPC integration candidate
`borrow-adapter.sql` and `patch-borrow.sql` retain the existing customer, salesman, batch, location and stock permission checks, and patch both exact observed borrow writers plus the existing internal cost lookup. At receipt, total acquisition carrying value = current company-wide GOOD pool value × borrowed quantity ÷ current GOOD quantity, rounded to six decimals; a documented zero average is valid, but no current quantity/average is a hard stop (no arbitrary last-purchase fallback). Each actual incoming expiry part receives its allocated original basis and in-kind obligation. Return consumes current pooled carrying value and exact original obligation basis independently; the difference is recorded in V2 settlement, outside sale COGS. Original legacy return rows retain their old zero-monetary snapshot for compatibility; the mapped V2 event/settlement is authoritative. Existing batch and borrower balance updates are committed or rolled back with V2 postings and explicit expiry ledger. The actual stock-flow route persists its retry identity. Historical open borrow obligations still need approved opening reconciliation; the separate Stock Settlement reporting classification is approved, with final general-ledger/opening-account reconciliation before activation. Existing UI must send actual expiry parts before cutover. No additional cash/payment or purchase expense is created.

### Stock Loan and Stock Settlement reporting integration
Approved public naming: **Stock Loan**, **Stock Loan Return**, **Outstanding Stock Loans**; the monthly income statement uses **Stock Settlement**. Keep original BORROW / CUSTOMER_BORROW event types, document IDs, IDs in the audit trail, RPC names and permission keys unchanged. `finance-reporting.sql` (install after `advanced.sql`) reads immutable return obligations and bridge events: original obligation basis less current inventory carrying value is gain, the opposite is loss. Return cost/cost basis and gain/loss must link to the same original event; incomplete/unmapped returns block the report. Settlement is a noncash operating gain/loss outside sale COGS, separately displayed after operating expenses. There is no manufactured expense, bank movement or additional financial journal. Exact totals are kept to six decimals; net rounded once to statement cents, with display rounding separately identified. Operating profit, downstream income, net profit and retained earnings incorporate the signed net once. The existing dashboard consumes the corrected income statement.

`patch-finance.sql` checks live catalog hashes for the three actual `bb_cogs_daily_report`, `bb_cogs_monthly_report`, `bb_report_income_statement` functions and preserves access checks and pre-cutover behavior. Post-cutover daily/monthly COGS sum actual signed sale/return events; monthly details sum exact daily costs, with net quantity >0 required for a sale average. No fictional purchased/zero-cost quantities or legacy monthly cost base is returned for V2. The new V2 DTO requires updated clients before activation. Historical periods continue using their original functions, including monthly periodic COGS. The matching source snapshots are retained for isolated tests. The new test executes actual patched RPCs on the synthetic schema: $2.40 loss/$1.00 gain, retry, $4 sale COGS, return-only day, profit flow, old period unchanged, no manufactured expense, unauthorized access, unlinked return rejection and rollback.

`frontend/stock-loan-patches/` contains exact-base SHA-pinned proposed changes for stock management/dashboard labels and the desktop/mobile income and COGS reports, applied and syntax checked locally against fetched source snapshots. They are **not** installed in actual source branches or live apps. Before rollout, finish stock-flow UI integration, full-schema acceptance, all label variants and permission/bot checks, reconcile active expiry/valuation/claims/loans, verify versioned cache and native builds, and secure approval of cutover and recovery. Further complete journal/account balances and actual accounting reconciliation remain gates; no production write or release.

## Stock Flow expiry/save contract
`frontend/stock-flow-patches/` now prepares SHA-pinned desktop/mobile wiring for authenticated V2 capability, Stock Loan/Return expiry entry, canonical W/B expiry balances for the covered source paths, complete payload identity before save, and server-derived compatibility cost splits. See its README for explicit coverage and outstanding UI/prefill paths. A separate exact-source fixture tests the patched shared scripts and legacy fallback. This is an intermediate integration step: production remains unchanged and the full UI/cross-module cutover gates above still apply.

## Single quantity Stock Flow picker
`frontend/quantity-picker-patches/` builds on both earlier frontend patch bundles, version-gating a shared canonical quantity picker and editable movement rows for Batch Stock, Back Sale, Staff Allowance and Warehouse Damage. Source/dates remain server-authorized and the previous save/expiry contract removes the legacy cost split before posting. The actual desktop/mobile code paths are exercised with exact-pinned snapshots, including legacy fallback and changed-source rejection. See the bundle README for excluded workflows and the remaining activation gates.

### Remaining stock-report and movement-screen candidate

After `reporting.sql` and the schema-dependent legacy adapters, install `stock-read-model.sql` and then `patch-stock-read-model.sql` **only in the isolated rehearsal schema**. Existing public RPCs keep their permission checks and original shape in V1. V2 Live Stock returns canonical good and damaged carrying values; stock swap snapshot supplies the signed-in controller and scoped warehouse lots; open batch details verify exact quantities and show expiry rows. `frontend/remaining-stock-patches` is the next pinned patch layer. The V2 legacy batch editor action is intentionally unavailable pending complete edit parity; this is not yet a deployable release.

### Unified Batch Editor candidate

Apply `batch-edit-adapter.sql` then `patch-batch-edit.sql` in the isolated rehearsal, followed by the pinned `frontend/batch-editor-patches` UI layer. Stock IN/OUT corrections use explicitly selected expiry quantities and preserve original carrying value and issued/used balances; the old financial source split is generated only within the existing locked writer. The existing date and selling-window actions remain available according to their permissions. Approved header/location changes now update the current batch header and the existing audit record without changing posted movement snapshots. The prior restrictions on used/cancelled/closed batches and location access remain. This supersedes the initial read-model candidate's temporary stock-editor UI lock.

### Integrated client overlay verification (27-Dec-2026)

`stage-client-candidate.py <input-repo-directory> <new-output-directory>` verifies the first live-source and every intermediate Git blob SHA, applies all five client patch layers into a new independent output directory, and verifies every final blob. Inputs must contain the five repository directories named by the manifest; the output is a 31-file overlay, not a full deployed application or native build. The current main trees in all five repositories matched the exact input leases. The combined overlay was reconstructed against those exact source files and all 31 changed JavaScript/HTML files and 26 embedded scripts passed JavaScript syntax checking. The isolated accounting workflow including exact patched Batch Editor RPC tests passed. `client-candidate-overlay-manifest.json` records the exact verified final files. No production schema, stock history or application channels were changed.

Remaining release gates: full-schema rehearsal including all bot/prefill/alternate writers and actual device smoke tests, the approved accounting opening snapshot (including verified physical counts and expiry, values, damage and prior reversal basis), and a recovery rehearsal. The user elected to supply the physical reconciliation later; the new engine must remain disabled and native production feeds unchanged until the gates are satisfied.

## Purchase correction / invoice correction preparation

The approved policy is a dated noncash Purchase Cost Variance for the consumed
share of a received purchase cost correction. `purchase-correction.sql` tracks
purchase receipt quantity-equivalent attribution proportionally through the
moving-average inventory pool, carries shares into damage pools, and restores
original shares with exact original-cost sale reversals. Internal scope/expiry
transfers preserve shares. Acquisition sources without a known purchase receipt
do not invent a receipt share. Changes in supplier price, allocated discounts,
and currency-equivalent effective cost are appended as signed adjustments.
Each adjustment conserves the exact prior-to-revised receipt delta between
remaining inventory and variance; original receipt, quantity, expiry and COGS
events are unchanged. The two original admin purchase editor RPCs are patched
by exact source digest. Unreceived lines retain the existing editing rules.
An old receipt with no verified V2 attribution or a negative resulting pool
value fails closed, pending a documented opening/cost adjustment. A received
purchase date change also requires a separate audited period correction.
Install provenance before any V2 event or opening activation; the candidate
test executes both real purchase editor functions and checks both signed
corrections, original cost reversals, mixed currency, retry and permissions.
The income statement includes signed variance outside sale COGS. The desktop
and mobile report overlays show the same section and retain historical layout.

### Approved invoice edits and cancellation

Install `invoice-delta-plan.sql`, `invoice-edit-adapter.sql`,
`patch-invoice-edit.sql`, `invoice-cancel-adapter.sql` and
`patch-invoice-cancel.sql` after the existing core/bridge and purchase
provenance code. The actual permission-checked invoice editor now calls the
delta writer inside its existing transaction. Exact-product replacements
are normalized as old-line removal and new exact line; the invoice ID and
original stock activity rows remain unchanged. Quantity reductions restore
the last available original sale fragments at their original COGS and expiry;
increases use current moving average and FEFO. Existing batch group lines
use verified SKU allocations. Technical bucket counters remain server-owned
and batch status follows the original reopen/refresh policy. A private
transaction/line context prevents original stock insert triggers from
double-posting newly inserted correction lines. Later return source helpers
see the current allocation, not gross historical issue quantities.

The active-period rule protects original historical periods; posted invoice
date/location still require a separate audited date/routing correction,
and quantity edits after physical returns keep the existing restriction.
COGS deltas are dated on the correction business day. Revenue and payment
changes retain the existing open-period invoice editor policy. The existing
wallet/AR wrappers and permission/audit paths are preserved. No new exposed
API or grants. Existing pre-cutover invoice costs without verified V2
provenance cannot be silently edited.

Same-day archival cancellation uses effective original stock fragments,
not gross quantities already reversed by corrections, and posts canonical
inverses before the active invoice/source link is removed. Older invoices
must use dated invoice reversal. Correction history is retained in the
cancellation archive; originally issued stock rows are never deleted.
Exact-source patches preserve the legacy cancellation path while disabled.

Regression tests execute the actual patched invoice core in a catalog-column
synthetic schema, exercise original-cost reductions/current-average increases,
price-only edits, retries, new lines and batch counters, and test source
projection, later return and cancellation inverse handling. Full production
schema rehearsal (including real wallet/cash/photo archive, bot and alternate
writers), reconciliation, native/PWA acceptance and recovery rehearsal are
still release gates. Production remains untouched; no app channel published.

## Final integrated candidate refresh (27-Dec-2026)

This supersedes the earlier 31-file/five-repository overlay description.
The eight exact-pinned patch layers reconstruct **32 changed files across six
repositories**, including salesman's Report Damage, warehouse receipt, and
expiry-date adjustment. All 32 JavaScript/HTML files and 32 executable
JavaScript scripts were syntax checked against the verified combined overlay.

Reported batch damage transfers the carrying cost into identified held-damage
lots without charging a second loss when the warehouse receives the goods.
Explicit expiry selections preserve report provenance and support partial
warehouse receipts. The read models expose only authorized expiry/quantity
data. The retired damage writers reject V2 calls; the original V1 paths remain
unchanged when disabled.

Admin expiry correction uses the existing Stock Adjustment permission and
save RPC. It records an atomic audited date-only transfer, with exact retry,
open-period and authorized-location checks; quantity, carrying value, COGS
and historical movement rows do not change. Warehouse adjustment has a
responsive UI; open-batch adjustment is supported by the backend only.
Damage expiry correction remains excluded until its provenance can be safely
reallocated.

`catalog-preflight.sql` is a read-only pre-install catalog lease: all 30
observed direct stock writers matched production source MD5 at this check,
and the V2 namespace did not exist. Any unexpected writer, missing writer or
digest drift must be reviewed before installation. This catalog check is not
a substitute for running the actual full schema, triggers, permissions and
external bot/prefill clients in a separate rehearsal.

No production schema/code/channel changes, opening activation, or physical
reconciliation were performed in the candidate preparation sessions.

### Prefill and bot route review

The public invoice editor wrapper was tested as shipped: registered-wallet
relabel without an allocation is rejected, a bad cash-plus-bank split after
stock correction rolls back both stock and invoice changes, and a valid split
with an unchanged grand total generates both payments. The normal V2 stock
delta remains intact. This is not an end-to-end registered-wallet or real
photo/archive rehearsal.

The three live prefill Edge Functions (`bb-stock-allocation-prefill` v9,
`bb-batch-transfer-prefill` v5, `bb-back-sale-prefill` v8) store/read/consume
planning payloads; they do not post inventory. They preserve item and expiry
fields. The corresponding exact loader scripts now wait for V2 readiness and
verify quantity, source, dates and live canonical lots before consuming a
prefill. In V2 the two batch loaders no longer default the planned quantity
into a purchased-cost bucket. The Back Sale loader also verifies the consumed
payload equals the reviewed one. Invalid/stale plans fail before claim;
conflicting or unconfirmed claims cannot post the proposed V2 lines. The
legacy behavior remains in V1. The existing destructive one-time consume
service is retained; an interrupted consume may require recovery from the
planner's local history. Final stock posting still verifies the current lots
atomically and does not reserve stock during planning.

The Batch Transfer planner now displays physical total only. The combined
client overlay is **37 files in seven repositories** (nine exact patch layers).
The pure planner contract, real pinned loader patch application, JS syntax,
both loader references, stale dates/quantity/source and claim identity are
tested. Browser/device end-to-end acceptance remains outstanding.

Read-only review of deployed Edge Function source showed no direct writes
or zero-cost dependencies on stock_activity, stock_batch_items, or
bb_flow_expiry in the three prefill functions, stock allocation Telegram
v14, Sangha's bb-staff-assistant-v3 v41, bb-bank-assistant v112, or Serey v29.
The bot review is a static source inspection, not an executed Telegram test.
No Edge Function was deployed or changed.

## Empty full-schema Supabase rehearsal (27-Dec-2026)

The approved isolated Supabase development branch `inventory-v2-rehearsal` was
created without production records. Automatic historical migration replay
failed because the recorded migration history does not contain the original
base schema. A schema-only reconstruction from the parent's read-only catalog
restored 191 application tables, 781 original application functions (verified
definition hashes), 20 views, 841 constraints, 488 indexes, 10 policies and
186 application triggers plus the auth user sync trigger. Five outbound
notification triggers were disabled on this branch; no production secrets,
cron jobs, Edge Functions, storage files or transaction data were copied.
The Supabase branch's automatic migration status remains MIGRATIONS_FAILED;
do not merge this branch or treat it as an automated deployment rehearsal.

All 33 candidate SQL files compiled and installed together on the isolated
schema. Full-schema testing identified and fixed two cancellation defects:
an invalid WHERE replacement in the cancellation preview and an ambiguous
stock movement alias in the correction archive. Both are corrected in
`patch-invoice-cancel.sql` and covered by the source regression test.

Run `tests/staging-rehearsal.sql` only on the explicitly selected, empty,
disposable rehearsal project. It uses the original authenticated application
RPCs, real triggers and permissions, synthetic master records and a temporary
cutover inside a single transaction. It verifies purchase plus promotions,
independent free receipt, FEFO direct sale, expiry correction and retry,
original-cost reductions, current-average increases, oversell rejection,
same-day edited invoice cancellation and archive, batch issue/edit counters
and Back Sale, older invoice cancellation rejection and dated reversal,
daily/monthly COGS, purchase price correction and purchase variance,
Stock Loan/Return and settlement reporting, damage custody, write-off,
staff allowance, and denied location/unknown-user/private schema access.

Observed PASS: 25 immutable inventory events; ending GOOD quantity 14 with
USD 37.80 carrying value, plus one damaged unit at USD 2.70; net sale COGS
USD 6.00; purchase correction USD 5.00 inventory and USD 1.00 variance;
Stock Settlement loss USD 1.10; two noncash expenses totaling USD 5.40.
Verified after rollback that the branch had zero users, stock movements,
invoices, expenses, inventory events and pools, and the gate was disabled.
The dated reversal fixture now uses the quantity-only API; it reran successfully
after the additional reversal and sale compatibility patches described below.
This is not a complete end-to-end release test.

## Quantity-only sale/reversal and expanded rehearsal (28-Dec-2026)

The complete schema candidate has 38 ordered SQL scripts. The actual sale
core derives the technical compatibility split from current locked stock,
never from the operator's costing selection. Original permissions, invoice
IDs, payment/AR workflow, daily business dates and movement posting remain
in the existing authorized RPC. The common direct-sale balance RPC now
reports canonical warehouse availability and an explicit version marker.
The original inactive V1 source selection remains supported.

The return planner derives remaining quantities from immutable original sale
parts and already posted returns/corrections, or reconciled pre-cutover
basis. Exact returns require only quantity. For partial mixed-SKU group
returns, the operator specifies the actual returned physical products; the
server restores original COGS and derives compatibility buckets. Full group
returns can be automatic. Existing open-batch and warehouse/other open-batch
destination routes, permissions and AR/payment logic remain in place.
Older printed-number return writers fail closed while active. The current
candidate still requires a verified stock basis for tracked items; physical
customer returns without an actual expiry remain explicitly Unknown. A revenue-only line with no original stock issue is handled as a financial-only
return, with no fabricated stock movement, expiry or destination.

The eleven client layers reconstruct 44 changed files across nine source
repositories. All 40 original source blobs were refetched and matched their
leases, every intermediate and final hash matched, and the candidate overlay
manifest was reproduced exactly. The shared new-invoice source controls and
desktop/mobile entrypoints use the server version; V2 removes cost selection
while retaining product quantities and selling-unit validation. Reversal
controls expose actual SKU quantities and verified destinations, not cost
buckets. Candidate JavaScript function tests execute the actual patched
functions with a simulated DOM and RPC versions. Real browser and native
device acceptance are still separate; the local Chromium executable is
unavailable.

Observed all four empty full-schema rollback rehearsals:
- `tests/staging-rehearsal.sql`: PASS, 25 events; GOOD 14 units at USD 37.80,
  one damaged unit at USD 2.70, net sale COGS USD 6.00.
- `tests/staging-movements-rehearsal.sql`: PASS, 19 events; 18 units at
  USD 34.40, USD 1.60 supplier recovery; many-to-many stock swap, batch
  editor quantities and header, reported held damage partial dated receipt,
  replacement exchange and KHR/USD supplier settlement.
- `tests/staging-reversals-rehearsal.sql`: PASS, 15 events; all 19 units
  and USD 36.00 restored, zero net sale COGS. Direct mixed technical sale
  and partial/full quantity-only reversal, canonical sale balance reader,
  multi-SKU group partial return and routed full reversal, wrong SKU and
  out-of-period return rejection.
- `tests/staging-service-rehearsal.sql`: PASS, 7 events; all 19 units and USD
  36.00 retained, zero net sale COGS, 3 revenue-only returns. Direct credit
  service partial/full reversals and a mixed stock/service closed-batch
  reversal to another open batch retain the existing financial workflow.

Remaining release gates: full-schema concurrency and edge cases; final
browser/PWA/native-device and actual bot/prefill end-to-end tests; approved
opening values, expiry and legacy return/obligation bases; a migration and
recovery rehearsal. Production was not installed or activated, actual
inventory and app feeds remain unchanged. The isolated branch remains
available for continuation and may incur branch usage charges. Its automatic
historical migration replay remains MIGRATIONS_FAILED despite the healthy
manually reconstructed schema; do not merge that Supabase branch.

## Approved opening obligations and stock-register verification

The 39th ordered candidate script, `opening-obligations.sql`, adds the
private, one-shot `seed_approved_opening` loader. It requires a month-start
cutoff, an explicit approval/evidence reference, matching existing warehouse,
damage and open-batch quantities, an exact dated/Unknown lot census, and the
original historical carrying bases. It rejects legacy stock movements on or
after the proposed cutoff, missing open obligations, invalid original-sale
links, damage receipt quantities that do not match the legacy allocations,
unattributed held damage, and repeat initialization. A failed preparation
rolls back the entire seed. The caller must freeze existing writers and use
the final reconciled records; company warehouse totals are checked, and
location-specific census/values must be independently approved.

The loader does not activate the engine, fabricate historical movement events,
or change the legacy registers. Opening Stock Loans, pending exchanges,
supplier recoveries and unposted writeoffs retain their original reference,
booked value and explicitly approved remaining basis. Historical partial
settlements are carried in separate baseline fields, not duplicated in the
new-period settlement or COGS ledger. Damaged warehouse stock is attributable
to actual receipt rows and held batch damage to its existing report and
specific canonical pool. Opening input is stored as an immutable private
approval record; client roles have neither schema usage nor loader execute
privilege.

Read-only production observation on 28-Dec-2026: one open Stock Loan item
(one unit), no open supplier recovery or exchange, no held damage reports,
no unposted deduct-as-cost clearance, and 44 historical damaged receipt
rows with 102 units remaining under the existing clearance allocation
register. These are diagnostics, not a physical census or final valuation.

`tests/staging-opening-rehearsal.sql` uses genuine disabled V1 writers for
purchase, batch, loan and partial return, damage, exchange and partial receipt,
recovery and partial payment, and unposted writeoff. The synthetic V1 held
report date is adjusted only inside the rollback fixture to model an older
report. It rejects a quantity mismatch, missing obligations, duplicate seed
and client access. It prepares an approved test opening with zero V2 events,
then temporarily enables the engine inside that same rollback transaction
and settles via the actual authorized RPCs. PASS: 4 new stock events,
12 units / USD 35.00 ending inventory, zero sale COGS, historical recovery
payment retained without a duplicate V2 payment, and one new authorized
writeoff expense. All earlier full-schema rollback tests also passed after
installing the opening settlement adapter.

The earlier four V2 foreign-key index advisories are addressed by indexes on
the actual settlement/receipt lookups. Private RLS without app policies is
intentional; unused-index diagnostics in the empty test branch are not proof
of redundant production indexes. No production deployment, cutover or update
feed changes. Historical purchase cost corrections continue to fail closed
where pre-cutover receipt provenance has not been documented; this requires
an approved opening accounting adjustment rather than fabricated attribution.
Final release needs the actual approved opening values, original sale basis,
concurrency, browser/device/bot acceptance and recovery rehearsals.

## Interruption, cross-period returns and client checks (28-Dec-2026)

Two more disposable branch tests were executed inside rollback transactions.
* `tests/staging-interruption.sql` observes the real SKU and Stock Flow transaction
  locks after a purchase, injects a failure after deferred posting, verifies no
  residual request, stock, expiry, pool or event rows, then retries twice.
  Only one receipt posts, 12 units at USD 24.
* `tests/staging-legacy-return.sql` issues a V1 credit invoice, prepares an
  opening with an independently supplied USD 2 historical unit basis and USD 3
  moving average, and reverses two and then three units in V2. The test verifies
  USD -4 and cumulative USD -10 COGS, zero outstanding, USD 43 closing stock
  and no V2 entries dated before the cutoff. Real historical evidence remains
  necessary to populate the original sale bases.

The isolated PostgreSQL CI bridge test now holds the SKU lock in a second
session, waits for the actual lock, requires the contending invoice to time
out with zero partial rows, then races two invoices against the same stock.
The Supabase connector serialized our full-schema write test calls. A separate
full-schema simultaneous writer test and backup restore remain outstanding.

The Chrome test runs the pinned reversal page DOM with external resources
blocked and startup replaced by synthetic inputs at 390 and 1366 px widths.
It covers product selection, fractional quantities, destination routing,
full reversals and service-only returns. This does not test the mobile wrapper,
native installers or real authentication.

Run `node tests/edge-prefill-contract.mjs <source-directory>` with Node 24
and separately retrieved files named bb-{stock-allocation,batch-transfer,back-sale}-prefill.ts.
Tests passed on the three deployed source revisions listed above using
in-memory auth and database adapters. They cover expiry preservation,
denial without location access and two attempts to consume the same record.
No remote Edge request, bot message or deployment is involved. Sangha v41
was checked again for direct inventory dependencies. External end-to-end
tests remain open.

## Full-schema contention, backup and historical returns

The 40th candidate script, `legacy-opening-check.sql`, checks the historical
reversal inventory basis before accepting an approved opening. For each
original issue it compares SKU, invoice line, technical source, quantity and
recorded movement value less prior physical returns. It checks the remaining
financial quantity independently. A missing allocation, conflicting source,
duplicate issue for one line/SKU/source, excess quantity or cent discrepancy
stops the seed and rolls back the transaction. Historical movement amounts
are the proposed control totals for this check. If approved historical COGS
differs, investigate and document the exception before proceeding. Do not
change prior transactions to make the check pass. The diagnostic in
`diagnostics/legacy-sale-basis.sql` is read-only and groups discrepancies.
The test `tests/staging-prior-return.sql` rejects missing basis, overstated
quantity and a one-cent valuation error. A five-unit USD 10 sale with a
synthetic prior USD 4.01 return restores exactly USD 5.99 on its final return.

The disposable rehearsal probe generator is excluded from the install bundle.
On an empty isolated project only, apply the generated private test helpers,
call rehearsal_probe() in session A and inspect the SKU and Stock Flow
transaction locks using pg_try_advisory_xact_lock in session B during its
seven-second hold. Both locks were unavailable, an unrelated SKU was free,
and the second session saw no fixture data. Both became available after
rollback. Holding the SKU lock for five seconds in one session while calling
rehearsal_retry() in another forced an actual receipt timeout, then a
successful retry and a deduplicated repeat. Both helpers were dropped and
the branch was verified empty and disabled. This tests real overlapping
sessions with one active stock writer. The two competing invoice writers run
on the isolated PostgreSQL CI fixture.

The CI restore job uses pg_dump and transactional pg_restore into a fresh
synthetic database and compares tables, functions and triggers. It verifies
private access, immutable history and a new invoice consuming the last unit
after restore, with USD 10 total sale COGS and the original database unchanged.
This does not verify a production backup or a complete Supabase restore.

Run `node tests/sangha-invoice.mjs <separately-retrieved-assistant-index.ts>`
on Node 24. The deployed Sangha v41 invoice and receivable display functions
were tested offline using the synthetic post-reversal invoice returned by
the full database rehearsal. The original invoice displayed as reversed
with zero outstanding and was excluded from the open invoice count. The
remaining KHR balance retained its currency. This test uses mock transport,
profile and query adapters. No live Telegram activity is generated.

The stock picker CI test runs the real desktop and mobile dialog creation,
step button, availability, stale source, excess quantity and fractional
confirmation code with synthetic lot data under Chrome. The test uses
the quantity and remaining-stock patch layers and isolated callbacks.
Full packaged device and network testing remain separate.

## Package and pre-install readiness (28-Dec-2026)

The isolated native workflow uses the verified V82 Android release and the
pinned Windows 0.3.91 desktop source. It reconstructs the 44 shared assets,
merges only their reviewed changes into the actual native variants, preserves
local URLs and checks script syntax and version pins. The Android review
creates an unsigned, aligned APK with exactly the same manifest, permissions,
DEX and noncandidate payload. The Windows job compiles the self-contained
application on a Windows runner and checks all 32 module folders plus the
44 exact updated web files. No package is signed with a release key, uploaded,
installed or executed. Chrome checks isolated controls extracted from the actual
native asset bundles with network access blocked.

For Cloud/PWA, run `stage-pwa-candidate.py` with the same pinned repositories
and the original Dashboard mobile.html and sw.js. This produces 46 files
including the two PWA-only shell changes. The new cache name and three menu
script pins agree with the HTML, precache and injected router. The service
worker VM test exercises rejection of a missing critical script, activation
only after successful install, clearing only older shell caches, cached shell
launch, and leaving API requests and writes alone. It uses no network.

`catalog-checks.py` emits a single read-only summary for the audited 30 stock
writers and eight additional RPCs. On 28-Dec-2026 the production summary
returned 30 and 8 matches, two empty difference arrays, and candidate absent.
The same query now guards the start of the hash-pinned 40-file SQL assembly
inside the outer install transaction. The reconstructed rehearsal project
correctly rejected a repeat install while enabled remained false and all
event, pool and lot tables were empty. It is insufficient to check these
hashes once and then allow intervening deployments: maintenance and a fresh
catalog verification are necessary at actual cutover.

The historical branch replay failure is confirmed from the original Supabase
Postgres log (27-Dec-2026 12:49:31 UTC): relation public.clients does not
exist. Production has 505 recorded migrations; its legacy base schema is
absent from that replay, and the reconstructed test branch has its own
34 migration records. Do not reset, rebase or merge the reconstructed branch.
Instead use the reviewed current-schema baseline and ordered candidate
assembly for a future fresh empty rehearsal; repair historical replay in a
separate baseline-management project rather than changing the production
migration ledger. The exact first apply on a pristine current production
schema still needs an approved backup/restore rehearsal.

`tests/staging-wallet-cash.sql` is a ninth full-schema rollback rehearsal.
A registered KHR 60,000 receipt was assigned to a customer group, with USD 10
and KHR 20,000 sales cleared by an ordinary location-assigned editor using
the real group-wallet FIFO RPC and a 4,000 KHR/USD rate. Wallet management
remained admin-only. A repeat attempt against the depleted receipt failed.
An ordinary editor also saved a paid USD cash invoice, could not issue at an
unassigned location, and could not save an oversold paid invoice. The
result was three payments, eight remaining units, USD 16 inventory and
USD 8 COGS. Payment-only clearing produced no stock events. After rollback,
the rehearsal has zero users, payments, invoices, wallets or V2 events;
the control remains disabled.

## Recorded opening and post-cutover count correction (28-Dec-2026)

Physical reconciliation is a separate operator task, not a development
prerequisite. `diagnostics/recorded-opening-preview.sql` produces a read-only
draft from the actual warehouse register and open sales-batch counters,
without a stock posting or valuation change. Preserve the existing reported
good-stock value per SKU, use original sale and outstanding obligation
basis, and retain identifiable expiry evidence. Where legacy date ledgers
are incomplete or overallocated, retain the provable minimum per date and
mark only the remaining quantity Unknown. Do not invent printed dates.
Closed historical differences are exposed, not silently corrected. Use
the complete JSON and evidence from a freshly frozen snapshot for actual
cutover approval. The snapshot, its approval reference, and its quantities
must be revalidated inside the cutover transaction; neither this diagnostic
nor its tests turn the engine on.

The read-only production register observed 28-Dec-2026 (08:13 UTC+7):
15,390 good units / USD 35,551.53; 102 damaged units / USD 406.64;
no held damage; 203 lots (good: 9,861 dated and 5,529 Unknown),
9,244 remaining historical sale bases, one open loan and no structural
blocking check. Two legacy aggregate differences (GF-190: 2,044 versus
2,046 operational units; KIRB-2L: 556 versus 557) reflect closed-batch
negative residues; the draft preserves value and actual open counters.
These figures are not a physical count or a frozen activation snapshot.
`tests/build-recorded-opening-rehearsal.py` generates a rollback-only
test using actual legacy writers and the same document-producing query;
the isolated schema seeded four pools and six lots, disabled, with no
new history. A full production snapshot has not been seeded.

The 41st hash-pinned script, `count-adjustment.sql`, implements the approved
Inventory Adjustment gain/loss policy. A V2 admin can open Count Adjustment
from either desktop or mobile stock adjustment, choose default warehouse
SKU/expiry and enter actual counted quantity plus reason. Gain and loss use
the exact current moving average; excess with no cost pool requires an
explicit approved USD unit cost and evidence. Missing stock may be
removed from Unknown; excess must have a real printed date. Quantity,
expiry, value, legacy stock register and immutable audit are one atomic
operation. Idempotent request and stale expected-quantity guards prevent
duplicate corrections. New count gain/loss appears separately in Income
Statement and is included once in operating profit, net income and
retained earnings, not sale COGS, cash, or expense transactions. Existing
expiry-only adjustment remains value-neutral. This count route is scoped
to the default warehouse, not open batches; it does not allow staff to
bypass admin or location permissions.

The isolated `tests/staging-count-adjustment.sql` rollback test exercises
gain USD 6, loss USD 8 and initially empty SKU approved gain USD 6.50,
with final 13 units, USD 28.50 and net adjustment gain USD 4.50; retry,
stale balance, unauthorized access and report checks passed. The actual
desktop/mobile report rendering is separately checked against synthetic
V2 and historical responses. No signing keys, release channels or
production writers are used in these tests. The branch remains a
candidate until the approved maintenance window, backup/restore check,
fresh verified opening snapshot, activation decision and native release.

See [RELEASE-CUTOVER.md](RELEASE-CUTOVER.md) for the approved 01-Jan-2027 date, guarded activation command and verified rehearsal evidence.
