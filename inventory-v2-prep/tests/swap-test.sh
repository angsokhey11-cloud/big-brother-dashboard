#!/usr/bin/env bash
set -euo pipefail
test "${PGDATABASE:-}" = inventory_test
psql -v ON_ERROR_STOP=1 -f inventory-v2-prep/tests/swap-fixture.sql
psql -v ON_ERROR_STOP=1 -f inventory-v2-prep/swap-adapter.sql
printf "set check_function_bodies=off; do \$\$ begin execute convert_from(decode('%s','base64'),'UTF8'); end \$\$;\n" "$(base64 -w0 inventory-v2-prep/tests/snapshot-adjustment.sql)" |
 psql -v ON_ERROR_STOP=1 >/dev/null
psql -v ON_ERROR_STOP=1 -f inventory-v2-prep/patch-swap.sql
psql -v ON_ERROR_STOP=1 -f inventory-v2-prep/tests/swap-rpc-test.sql
test "$(psql -Atc 'select count(*) from public.stock_activity')" = 0
test "$(psql -Atc 'select count(*) from bb_inventory_v2.advanced_document')" = 0
echo 'PASS actual patched swap RPC, linked technical rows, value conservation and rollback'
