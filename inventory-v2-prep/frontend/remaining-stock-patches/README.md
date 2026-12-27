# Remaining Stock Flow and Stock Report candidate (version-gated)

Apply these patches only after the preceding Stock Loan, Stock Flow, and quantity-picker patches in the version-pinned sequence. The manifest records exact input and output Git blobs. Source fixtures are read-only code excerpts, not production records.

- Stock Flow: unified damage clearance, authorized canonical damaged expiry quantities, supplier filter, end-to-end quantity-only draft, four-decimal damage precision; existing V1 path retained.
- Real open-batch carry-forward: single transferable quantity, FEFO expiry parts, secure existing transfer RPC, same-request retry, source-generation validation.
- Swap: unified warehouse balance and current average, explicit OUT expiry quantities and actual IN expiry dates, actor-bound controller, stable local request ID and lookup on uncertain response. Displayed estimate is not the final carrying value.
- Live Stock: canonical quantities, value by warehouse/open-batch/damage, current average, accessible date drill-down. Stock expiry types are aggregated, not a new grant to particular locations. Closed batch history is unchanged; open batch detail verifies legacy pending counts before adding lot rows.
- Open-batch legacy editor: candidate deliberately does not expose the unverified legacy quantity edit when unified mode is enabled; close remains available under the original permission. True metadata/quantity editor parity and native smoke tests are prerequisites for production activation.

Run `bash inventory-v2-prep/tests/remaining-stock-test.sh` and the isolated PostgreSQL `stock-read-test.sh`. Do not run these fixtures on production. Do not activate based on these synthetic fixtures alone. Physical quantities by scope and expiry plus agreed opening values must be signed off and the full-schema rehearsal and rollback/recovery completed. No native release here.
