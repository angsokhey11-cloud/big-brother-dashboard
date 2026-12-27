#!/usr/bin/env bash
set -euo pipefail
test "${PGDATABASE:-}" = inventory_test
psql -v ON_ERROR_STOP=1 -f inventory-v2-prep/tests/batch-edit-fixture.sql
psql -v ON_ERROR_STOP=1 -f inventory-v2-prep/batch-edit-adapter.sql
for name in bb_stock_edit_batch_items bb_stock_batch_edit_options bb_stock_edit_batch_header bb_stock_edit_batch_location; do
 printf "set check_function_bodies=off; do \$\$ begin execute convert_from(decode('%s','base64'),'UTF8'); end \$\$;\n" "$(base64 -w0 inventory-v2-prep/tests/snapshot-$name.sql)" |
  psql -v ON_ERROR_STOP=1 >/dev/null
done
psql -v ON_ERROR_STOP=1 -f inventory-v2-prep/patch-batch-edit.sql
psql -v ON_ERROR_STOP=1 -f inventory-v2-prep/tests/batch-edit-rpc-test.sql
test "$(psql -Atc 'select count(*) from bb_inventory_v2.event')" = 0
test "$(psql -Atc 'select count(*) from public.stock_batch_edit_audit')" = 0
test "$(psql -Atc 'select enabled from bb_inventory_v2.control')" = f
