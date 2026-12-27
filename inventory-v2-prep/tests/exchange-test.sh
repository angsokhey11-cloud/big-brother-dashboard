#!/usr/bin/env bash
set -euo pipefail
test "${PGDATABASE:-}" = inventory_test
psql -v ON_ERROR_STOP=1 -f inventory-v2-prep/exchange-adapter.sql
for f in inventory-v2-prep/tests/snapshot-bb_stock_receive_damage_exchange.sql inventory-v2-prep/tests/snapshot-stock-save-movement.sql; do
 printf "set check_function_bodies=off; do \$\$ begin execute convert_from(decode('%s','base64'),'UTF8'); end \$\$;\n" "$(base64 -w0 "$f")" | psql -v ON_ERROR_STOP=1 >/dev/null
done
psql -v ON_ERROR_STOP=1 -f inventory-v2-prep/patch-exchange.sql
psql -v ON_ERROR_STOP=1 -f inventory-v2-prep/tests/exchange-rpc-test.sql
test "$(psql -Atc 'select count(*) from public.stock_activity')" = 0
test "$(psql -Atc 'select count(*) from bb_inventory_v2.obligation_settlement')" = 0
echo 'PASS actual stock flow route and exchange RPC with multi-part replacement'
