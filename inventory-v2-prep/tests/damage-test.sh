#!/usr/bin/env bash
set -euo pipefail
test "${PGDATABASE:-}" = inventory_test
psql -v ON_ERROR_STOP=1 -f inventory-v2-prep/tests/damage-fixture.sql
psql -v ON_ERROR_STOP=1 -f inventory-v2-prep/damage-adapter.sql
for f in inventory-v2-prep/tests/snapshot-bb_stock_clear_damaged_v2.sql inventory-v2-prep/tests/snapshot-bb_stock_damage_post_inventory_writeoff.sql inventory-v2-prep/tests/snapshot-bb_stock_damage_post_zero_writeoff_v1.sql; do
 printf "set check_function_bodies=off; do \$\$ begin execute convert_from(decode('%s','base64'),'UTF8'); end \$\$;\n" "$(base64 -w0 "$f")" | psql -v ON_ERROR_STOP=1 >/dev/null
done
psql -v ON_ERROR_STOP=1 -f inventory-v2-prep/patch-damage.sql
psql -v ON_ERROR_STOP=1 -f inventory-v2-prep/tests/damage-rpc-test.sql
test "$(psql -Atc 'select count(*) from public.stock_activity')" = 0
test "$(psql -Atc 'select count(*) from bb_inventory_v2.damage_receipt_part')" = 0
test "$(psql -Atc 'select count(*) from public.expenses')" = 0
echo 'PASS actual damage clearance and writeoff RPCs; canonical value, original source, expiry and rollback'
