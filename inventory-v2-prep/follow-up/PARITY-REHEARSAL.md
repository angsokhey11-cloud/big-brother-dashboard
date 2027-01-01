# Production-parity follow-up (01-Jan-2027)

The isolated schema was refreshed from current inventory-related function definitions, including the latest same-group/same-carrying-cost swap rule and legacy COGS override functions. Only empty correction-table structures were created in rehearsal; no production customer records, correction records, credentials or scheduled jobs were copied. The existing transition patches were applied to the changed production definitions for the sale writer and COGS/report routes.

Fifteen of seventeen rollback suites passed immediately. Two outdated swap fixtures attempted swaps that are now prohibited by the actual production guard. Both fixtures were amended to exercise the current same-cost policy (including unequal-cost rejection and no partial change) and passed. The original non-swap accounting, exchange, write-off, obligations and historical-openings assertions remain in scope.

The new Chrome CI job applies the beginning-stock patch to the pinned current stock-report source blob, then checks the dialog at mobile and desktop sizes with synthetic records, including no invented values, permission failure, and accounting date formatting. The job is isolated and does not publish anything.
