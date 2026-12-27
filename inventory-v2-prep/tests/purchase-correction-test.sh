#!/usr/bin/env bash
set -euo pipefail
test "${PGDATABASE:-}" = inventory_test
for f in inventory-v2-prep/tests/snapshot-bb_purchase_edit_costs.sql inventory-v2-prep/tests/snapshot-bb_purchase_edit_save.sql; do
 printf "set check_function_bodies=off; do \$\$ begin execute convert_from(decode('%s','base64'),'UTF8'); end \$\$;\n" "$(base64 -w0 "$f")" | psql -v ON_ERROR_STOP=1 >/dev/null
done
psql -v ON_ERROR_STOP=1 -f inventory-v2-prep/patch-purchase-correction.sql
psql -v ON_ERROR_STOP=1 -f inventory-v2-prep/tests/purchase-correction-test.sql
test "$(psql -Atc 'select count(*) from bb_inventory_v2.purchase_cost_adjustment')" = 0
test "$(psql -Atc 'select enabled from bb_inventory_v2.control')" = f
