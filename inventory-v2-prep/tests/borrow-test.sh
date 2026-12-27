#!/usr/bin/env bash
set -euo pipefail
test "${PGDATABASE:-}" = inventory_test
psql -v ON_ERROR_STOP=1 -f inventory-v2-prep/tests/borrow-fixture.sql
psql -v ON_ERROR_STOP=1 -f inventory-v2-prep/borrow-adapter.sql
for f in inventory-v2-prep/tests/snapshot-bb_stock_save_customer_borrow.sql inventory-v2-prep/tests/snapshot-bb_stock_clear_customer_borrow.sql inventory-v2-prep/tests/snapshot-bb_stock_borrow_cost_basis_internal.sql; do
 printf "set check_function_bodies=off; do \$\$ begin execute convert_from(decode('%s','base64'),'UTF8'); end \$\$;\n" "$(base64 -w0 "$f")" | psql -v ON_ERROR_STOP=1 >/dev/null
done
psql -v ON_ERROR_STOP=1 -f inventory-v2-prep/patch-borrow.sql
psql -v ON_ERROR_STOP=1 -f inventory-v2-prep/tests/borrow-rpc-test.sql
test "$(psql -Atc 'select count(*) from public.stock_customer_borrows')" = 0
test "$(psql -Atc 'select count(*) from bb_inventory_v2.advanced_document')" = 0
echo 'PASS actual borrow issue/clearance RPCs, average cost, variance, expiry and rollback'
