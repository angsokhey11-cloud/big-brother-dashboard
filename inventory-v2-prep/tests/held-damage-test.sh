#!/usr/bin/env bash
set -euo pipefail
test "${PGDATABASE:-}" = inventory_test
# Check exact source text. The two new report tables must exist when the
# helper compiles; create fixture inside a dedicated rollback for the test.
# Install fixture tables before helper, then test in an explicit rollback.
sed -n '/^create table public.bb_batch_damage_reports/,/^alter table public.stock_batches/p' inventory-v2-prep/tests/held-damage-test.sql | psql -v ON_ERROR_STOP=1
psql -v ON_ERROR_STOP=1 -f inventory-v2-prep/held-damage-adapter.sql
for name in bb_salesman_report_batch_damage bb_stock_receive_reported_batch_damage bb_batch_damage_pending; do
 printf "set check_function_bodies=off; do \$\$ begin execute convert_from(decode('%s','base64'),'UTF8'); end \$\$;\n" "$(base64 -w0 inventory-v2-prep/tests/snapshot-$name.sql)" | psql -v ON_ERROR_STOP=1 >/dev/null
done
psql -v ON_ERROR_STOP=1 -f inventory-v2-prep/patch-held-damage.sql
sed '/^create table public.bb_batch_damage_reports/,/^alter table public.stock_batches/d' inventory-v2-prep/tests/held-damage-test.sql | psql -v ON_ERROR_STOP=1
test "$(psql -Atc 'select count(*) from bb_inventory_v2.held_damage_request')" = 0
test "$(psql -Atc 'select count(*) from public.bb_batch_damage_reports')" = 0
