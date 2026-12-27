#!/usr/bin/env bash
set -euo pipefail
test "${PGDATABASE:-}" = inventory_test
{
 echo 'set check_function_bodies=off; create schema if not exists private;'
 for f in inventory-v2-prep/tests/snapshot-bb_sales_history_cancel_invoice_v1.sql inventory-v2-prep/tests/snapshot-bb_invoice_cancel_impact_v1.sql; do
  printf "do \$\$ begin execute convert_from(decode('%s','base64'),'UTF8'); end \$\$;\n" "$(base64 -w0 "$f")"
 done
 cat inventory-v2-prep/patch-invoice-cancel.sql
} | psql -v ON_ERROR_STOP=1
