# Stock Swap historical audit and production protection — 28-Dec-2026 Cambodia
## Scope
Read-only audit of every `public.stock_activity` row with movement type STOCK_ADJUSTMENT (verified no other adjustment/swap activity categories in the table at retrieval). 56 rows, 25 movement IDs, 15 SKUs, 24-Sep-2026 to 19-Dec-2026. Group classification uses current product_group_mapping; historical group assignments are not snapshotted. No original transaction was changed. The live inventory quantities below are a point-in-time snapshot, not final opening quantities.

## Principal evidence
- 7 early Champei transfers: 374 units OUT at $0.45, IN at zero; $168.30 outgoing value had no matching incoming value. STK-000232 added 170 units at $0.2279 instead of $0.45 ($37.76 short). Combined recorded imbalance for the historical Champei reclassification: $206.06. This is not the remaining carrying-value correction.
- Gaffney STK-000246/263/266: 96 zero-cost units entered; 94 removed at zero and 2 removed at $0.5999. Verify historical reason separately.
- STK-000381: 66 yogurt OUT, 78 yogurt IN, net +12 and +$6.72. STK-000382: Greenfield +1 / +$1.76. These may be physical corrections; do not reverse them simply for not being swaps.
- STK-009374, 19-Dec: 12 Champei Mixed OUT at $0.4496; 6 Taro and 6 Kirisu Strawberry Yogurt IN at $0.4496. STK-009376: 6 Kirisu Strawberry Yogurt OUT at $0.5581, Champei Strawberry IN at $0.5581. Two confirmed cross-current-group documents; they balanced ledger value while contaminating SKU cost.
- STK-004962: −$0.02 posted imbalance from split rounding. Later swaps generally balanced value but not always same carrying cost.
- Every historic adjustment/swap row has a null expiry date. Do not infer missing dates from current batches. V2 verified expiry plan remains mandatory; legacy swap date handling is unchanged by this narrow validation patch.

## Current saleable inventory cost review
All 15 affected SKUs had uniform positive purchase receipt unit-cost history; weighted cost below uses actual received line values / received quantities (including promotion quantity). No current zero-cost good quantity for these SKUs. Compare the **reported** total carrying value to rounded target value, not historic imbalance. Damaged stock, settlement claims, and other non-saleable pools not revalued. Proposed correction is provisional; rate-only rounding differences may be immaterial.

| SKU | Name | Quantity | Current carrying avg USD | Purchase basis USD | Receipt qty | Current value USD | Proposed value USD | Delta USD |
|---|---|---:|---:|---:|---:|---:|---:|---:|
| CH-O220 | Champei Milk Original Flavor 220ml | 0 | 0.000000 | 0.450000 | 468 | 0.00 | 0.00 | 0.00 |
| CHM-220 | Champei Milk Melon Flavor 220ml | 4 | 0.449109 | 0.450000 | 738 | 1.80 | 1.80 | 0.00 |
| CHM-M220 | Champei Milk (Mixed) | 3021 | 0.449517 | 0.450000 | 15785 | 1357.99 | 1359.45 | 1.46 |
| CHP-220 | Champei Milk Passion Flavor 220ml | 0 | 0.000000 | 0.450000 | 41 | 0.00 | 0.00 | 0.00 |
| CHS-220 | Champei Milk Strawberry Flavor 220ml | 6 | 0.558100 | 0.450000 | 4 | 3.35 | 2.70 | -0.65 |
| CHT-220 | Champei Milk Taro Flavor 220ml | 6 | 0.449600 | 0.450000 | 26 | 2.70 | 2.70 | 0.00 |
| GF-1L | Greenfield Fullcream 1L | 77 | 1.760000 | 1.760000 | 474 | 135.52 | 135.52 | 0.00 |
| GFN-S001 | Gaffney Sweetened Milk | 48 | 0.599934 | 0.604097 | 288 | 28.80 | 29.00 | 0.20 |
| KIR0-830 | Kirisu Milk 0% fat 830ml | 329 | 1.960000 | 1.960000 | 6304 | 644.84 | 644.84 | 0.00 |
| KIR3-2L | Kirisu Milk 3% fat 2L | 593 | 3.700000 | 3.700000 | 14636 | 2194.10 | 2194.10 | 0.00 |
| KIR3-830 | Kirisu Milk 3% fat 830ml | 916 | 1.960000 | 1.960000 | 16916 | 1795.36 | 1795.36 | 0.00 |
| KIRB-2L | Kirisu Milk Barista | 408 | 3.700000 | 3.700000 | 8928 | 1509.60 | 1509.60 | 0.00 |
| KIRP-Y135 | Kirisu Plain Yogurt 135g | 268 | 0.560000 | 0.560000 | 5616 | 150.08 | 150.08 | 0.00 |
| KIRS-Y135 | Kirisu Strawberry Yogurt 135g | 0 | 0.000000 | 0.560000 | 4374 | 0.00 | 0.00 | 0.00 |
| KIRV-Y135 | Kirisu Vanilla Yogurt 135g | 68 | 0.560000 | 0.560000 | 1584 | 38.08 | 38.08 | 0.00 |
Net proposed value change: USD 1.01. For 0-stock products no valuation correction is proposed. For Champei Melon and Taro the target rate differs but rounded current value is the same. A negative pending quantity of −126 was observed for Champei Mixed in BAT-000125 during separate live scope inspection; this is a reconciliation blocker, not a cost correction. Recompute quantities and exact values at cutover; confirm actual scope and source before recording any correction. Do not apply a legacy stock swap or rewrite invoices to change costs. Review separate accounting revaluation entry / approved V2 opening valuation, including whether already corrected December COGS creates any double count. **Approval still required.**

## All movement documents
| ID | Date | Net qty | Net recorded value | Current groups | Unknown/zero cost rows |
|---|---|---:|---:|---|---:|
| STK-000098 | 2026-09-24 | 0 | -13.50 | CMP-220ml-GRP | 1 |
| STK-000099 | 2026-09-24 | 0 | -12.15 | CMP-220ml-GRP | 1 |
| STK-000100 | 2026-09-24 | 0 | -18.45 | CMP-220ml-GRP | 1 |
| STK-000101 | 2026-09-24 | 0 | -1.80 | CMP-220ml-GRP | 1 |
| STK-000102 | 2026-09-24 | 0 | -11.70 | CMP-220ml-GRP | 1 |
| STK-000104 | 2026-09-24 | 0 | -18.00 | CMP-220ml-GRP | 1 |
| STK-000221 | 2026-09-26 | 0 | -92.70 | CMP-220ml-GRP | 1 |
| STK-000222 | 2026-09-26 | 0 | 0.00 | KIR-830-GRP | 0 |
| STK-000232 | 2026-09-26 | 0 | -37.76 | CMP-220ml-GRP | 0 |
| STK-000246 | 2026-09-26 | 96 | 0.00 | ungrouped | 1 |
| STK-000263 | 2026-09-26 | -94 | 0.00 | ungrouped | 1 |
| STK-000266 | 2026-09-26 | -2 | -1.20 | ungrouped | 0 |
| STK-000381 | 2026-10-02 | 12 | 6.72 | KIR-135-GRP | 0 |
| STK-000382 | 2026-10-02 | 1 | 1.76 | ungrouped | 0 |
| STK-002060 | 2026-10-24 | 0 | 0.00 | KIR-830-GRP | 0 |
| STK-002068 | 2026-10-24 | 0 | 0.00 | KIR-135-GRP | 0 |
| STK-003384 | 2026-11-03 | 0 | 0.00 | KIR-2L-GRP | 0 |
| STK-003388 | 2026-11-03 | 0 | 0.00 | CMP-220ml-GRP | 0 |
| STK-004960 | 2026-11-09 | 0 | 0.00 | KIR-135-GRP | 0 |
| STK-004962 | 2026-11-09 | 0 | -0.02 | CMP-220ml-GRP | 0 |
| STK-005436 | 2026-11-16 | 0 | 0.00 | CMP-220ml-GRP | 0 |
| STK-008554 | 2026-12-12 | 0 | 0.00 | KIR-830-GRP | 0 |
| STK-008562 | 2026-12-12 | 0 | 0.00 | KIR-830-GRP | 0 |
| STK-009374 | 2026-12-19 | 0 | 0.00 | CMP-220ml-GRP, KIR-135-GRP | 0 |
| STK-009376 | 2026-12-19 | 0 | 0.00 | KIR-135-GRP, CMP-220ml-GRP | 0 |

## All original adjustment entries
| Transaction | Document | Date | Direction/type | SKU | Quantity | Recorded unit cost | Signed line value |
|---|---|---|---|---|---:|---:|---:|
| TRX-000249 | STK-000098 | 2026-09-24 | Stock Adjustment Out | CHM-220 | 30.0000 | 0.4500 | -13.50 |
| TRX-000250 | STK-000098 | 2026-09-24 | Stock Adjustment In | CHM-M220 | 30.0000 | 0.0000 | 0.00 |
| TRX-000251 | STK-000099 | 2026-09-24 | Stock Adjustment Out | CH-O220 | 27.0000 | 0.4500 | -12.15 |
| TRX-000252 | STK-000099 | 2026-09-24 | Stock Adjustment In | CHM-M220 | 27.0000 | 0.0000 | 0.00 |
| TRX-000253 | STK-000100 | 2026-09-24 | Stock Adjustment Out | CHP-220 | 41.0000 | 0.4500 | -18.45 |
| TRX-000254 | STK-000100 | 2026-09-24 | Stock Adjustment In | CHM-M220 | 41.0000 | 0.0000 | 0.00 |
| TRX-000255 | STK-000101 | 2026-09-24 | Stock Adjustment Out | CHS-220 | 4.0000 | 0.4500 | -1.80 |
| TRX-000256 | STK-000101 | 2026-09-24 | Stock Adjustment In | CHM-M220 | 4.0000 | 0.0000 | 0.00 |
| TRX-000257 | STK-000102 | 2026-09-24 | Stock Adjustment Out | CHT-220 | 26.0000 | 0.4500 | -11.70 |
| TRX-000258 | STK-000102 | 2026-09-24 | Stock Adjustment In | CHM-M220 | 26.0000 | 0.0000 | 0.00 |
| TRX-000260 | STK-000104 | 2026-09-24 | Stock Adjustment Out | CHM-220 | 40.0000 | 0.4500 | -18.00 |
| TRX-000261 | STK-000104 | 2026-09-24 | Stock Adjustment In | CHM-M220 | 40.0000 | 0.0000 | 0.00 |
| TRX-000495 | STK-000221 | 2026-09-26 | Stock Adjustment Out | CHM-220 | 206.0000 | 0.4500 | -92.70 |
| TRX-000496 | STK-000221 | 2026-09-26 | Stock Adjustment In | CHM-M220 | 206.0000 | 0.0000 | 0.00 |
| TRX-000497 | STK-000222 | 2026-09-26 | Stock Adjustment In | KIR0-830 | 20.0000 | 1.9600 | 39.20 |
| TRX-000498 | STK-000222 | 2026-09-26 | Stock Adjustment Out | KIR3-830 | 20.0000 | 1.9600 | -39.20 |
| TRX-000549 | STK-000232 | 2026-09-26 | Stock Adjustment Out | CH-O220 | 170.0000 | 0.4500 | -76.50 |
| TRX-000550 | STK-000232 | 2026-09-26 | Stock Adjustment In | CHM-M220 | 170.0000 | 0.2279 | 38.74 |
| TRX-000580 | STK-000246 | 2026-09-26 | Stock Adjustment In | GFN-S001 | 96.0000 | 0.0000 | 0.00 |
| TRX-000606 | STK-000263 | 2026-09-26 | Stock Adjustment Out | GFN-S001 | 94.0000 | 0.0000 | 0.00 |
| TRX-000615 | STK-000266 | 2026-09-26 | Stock Adjustment Out | GFN-S001 | 2.0000 | 0.5999 | -1.20 |
| TRX-000894 | STK-000381 | 2026-10-02 | Stock Adjustment In | KIRP-Y135 | 62.0000 | 0.5600 | 34.72 |
| TRX-000895 | STK-000381 | 2026-10-02 | Stock Adjustment In | KIRS-Y135 | 16.0000 | 0.5600 | 8.96 |
| TRX-000896 | STK-000381 | 2026-10-02 | Stock Adjustment Out | KIRV-Y135 | 66.0000 | 0.5600 | -36.96 |
| TRX-000897 | STK-000382 | 2026-10-02 | Stock Adjustment In | GF-1L | 1.0000 | 1.7600 | 1.76 |
| TRX-004612 | STK-002060 | 2026-10-24 | Stock Swap In | KIR0-830 | 95.0000 | 1.9600 | 186.20 |
| TRX-004614 | STK-002060 | 2026-10-24 | Stock Swap Out | KIR3-830 | 95.0000 | 1.9600 | -186.20 |
| TRX-004638 | STK-002068 | 2026-10-24 | Stock Swap In | KIRV-Y135 | 3.0000 | 0.5600 | 1.68 |
| TRX-004640 | STK-002068 | 2026-10-24 | Stock Swap Out | KIRP-Y135 | 3.0000 | 0.5600 | -1.68 |
| TRX-007782 | STK-003384 | 2026-11-03 | Stock Swap In | KIRB-2L | 10.0000 | 3.7000 | 37.00 |
| TRX-007784 | STK-003384 | 2026-11-03 | Stock Swap Out | KIR3-2L | 10.0000 | 3.7000 | -37.00 |
| TRX-007812 | STK-003388 | 2026-11-03 | Stock Swap Out | CHM-220 | 75.0000 | 0.4500 | -33.75 |
| TRX-007814 | STK-003388 | 2026-11-03 | Stock Swap In | CHM-M220 | 75.0000 | 0.4500 | 33.75 |
| TRX-011624 | STK-004960 | 2026-11-09 | Stock Swap In | KIRV-Y135 | 2.0000 | 0.5600 | 1.12 |
| TRX-011626 | STK-004960 | 2026-11-09 | Stock Swap Out | KIRS-Y135 | 2.0000 | 0.5600 | -1.12 |
| TRX-011640 | STK-004962 | 2026-11-09 | Stock Swap Out | CHM-M220 | 60.0000 | 0.4412 | -26.47 |
| TRX-011642 | STK-004962 | 2026-11-09 | Stock Swap In | CH-O220 | 12.0000 | 0.4412 | 5.29 |
| TRX-011644 | STK-004962 | 2026-11-09 | Stock Swap In | CHM-220 | 12.0000 | 0.4412 | 5.29 |
| TRX-011646 | STK-004962 | 2026-11-09 | Stock Swap In | CHP-220 | 12.0000 | 0.4412 | 5.29 |
| TRX-011648 | STK-004962 | 2026-11-09 | Stock Swap In | CHS-220 | 12.0000 | 0.4412 | 5.29 |
| TRX-011650 | STK-004962 | 2026-11-09 | Stock Swap In | CHT-220 | 12.0000 | 0.4412 | 5.29 |
| TRX-012564 | STK-005436 | 2026-11-16 | Stock Swap In | CHM-M220 | 33.0000 | 0.4429 | 14.62 |
| TRX-012566 | STK-005436 | 2026-11-16 | Stock Swap Out | CHM-220 | 7.0000 | 0.4491 | -3.14 |
| TRX-012568 | STK-005436 | 2026-11-16 | Stock Swap Out | CH-O220 | 5.0000 | 0.4412 | -2.21 |
| TRX-012570 | STK-005436 | 2026-11-16 | Stock Swap Out | CHP-220 | 6.0000 | 0.4412 | -2.65 |
| TRX-012572 | STK-005436 | 2026-11-16 | Stock Swap Out | CHS-220 | 6.0000 | 0.4412 | -2.65 |
| TRX-012574 | STK-005436 | 2026-11-16 | Stock Swap Out | CHT-220 | 9.0000 | 0.4412 | -3.97 |
| TRX-019878 | STK-008554 | 2026-12-12 | Stock Swap Out | KIR3-830 | 240.0000 | 1.9600 | -470.40 |
| TRX-019880 | STK-008554 | 2026-12-12 | Stock Swap In | KIR0-830 | 240.0000 | 1.9600 | 470.40 |
| TRX-019948 | STK-008562 | 2026-12-12 | Stock Swap Out | KIR0-830 | 20.0000 | 1.9600 | -39.20 |
| TRX-019950 | STK-008562 | 2026-12-12 | Stock Swap In | KIR3-830 | 20.0000 | 1.9600 | 39.20 |
| TRX-021942 | STK-009374 | 2026-12-19 | Stock Swap Out | CHM-M220 | 12.0000 | 0.4496 | -5.40 |
| TRX-021944 | STK-009374 | 2026-12-19 | Stock Swap In | CHT-220 | 6.0000 | 0.4496 | 2.70 |
| TRX-021946 | STK-009374 | 2026-12-19 | Stock Swap In | KIRS-Y135 | 6.0000 | 0.4496 | 2.70 |
| TRX-021948 | STK-009376 | 2026-12-19 | Stock Swap Out | KIRS-Y135 | 6.0000 | 0.5581 | -3.35 |
| TRX-021950 | STK-009376 | 2026-12-19 | Stock Swap In | CHS-220 | 6.0000 | 0.5581 | 3.35 |

## Delivery
Production migration 20261228120116 stock_swap_active_group_and_known_cost_guard succeeded. Current legacy RPC and private V2 writer share same active product group validation, exact equal quantities, known compatible positive rate at respective posting precision (legacy 4 decimals, V2 6 decimals). No ungrouped or unknown cost swaps. If destination has zero stock, uniform verified positive purchase receipt history may provide known cost; no blind cost inheritance. Existing permissions are untouched; internal functions inaccessible to authenticated/anon. Production validation accepted same-group Kirisu 830ml and rejected cross-group and unequal Champei cost. Historic 56 rows preserved; V2 disabled, zero V2 events.

Isolated actual RPC rollback test covers wrong group, different rate, missing cost, ungrouped, legacy unbalanced quantities, valid legacy & V2 posting, V2 expiry qty, cent/value conservation, idempotency, eligibility snapshot. Web desktop/mobile shared UI code committed to stock-management main b987ee91b23c223a0ab1ba86fe360d2de4463e46 / bd34bca3cf62bc72e9c4192f619aac7c313a4022; JS syntax and eligibility unit checks passed. Native bundles not rebuilt and live Pages delivery not independently verified in this session. All old clients are still protected by server.
