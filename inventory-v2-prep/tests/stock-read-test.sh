#!/usr/bin/env bash
set -euo pipefail
test "${PGDATABASE:-}" = inventory_test
psql -v ON_ERROR_STOP=1 -f inventory-v2-prep/tests/stock-read-fixture.sql
psql -v ON_ERROR_STOP=1 -f inventory-v2-prep/stock-read-model.sql
for name in bb_stock_report_fast bb_stock_batch_report bb_stock_adjustment_snapshot; do
 printf "set check_function_bodies=off; do \$\$ begin execute convert_from(decode('%s','base64'),'UTF8'); end \$\$;\n" "$(base64 -w0 inventory-v2-prep/tests/snapshot-$name.sql)" | psql -v ON_ERROR_STOP=1 >/dev/null
done
psql -v ON_ERROR_STOP=1 -f inventory-v2-prep/patch-stock-read-model.sql
psql -v ON_ERROR_STOP=1 -f inventory-v2-prep/tests/stock-read-rpc-test.sql
test "$(psql -Atc 'select count(*) from bb_inventory_v2.event')" = 0
test "$(psql -Atc 'select enabled from bb_inventory_v2.control')" = f
