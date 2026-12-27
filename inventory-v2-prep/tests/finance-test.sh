#!/usr/bin/env bash
set -euo pipefail
test "${PGDATABASE:-}" = inventory_test
psql -v ON_ERROR_STOP=1 -f inventory-v2-prep/tests/finance-fixture.sql
psql -v ON_ERROR_STOP=1 -f inventory-v2-prep/finance-reporting.sql
for f in inventory-v2-prep/tests/snapshot-bb_report_income_statement.sql inventory-v2-prep/tests/snapshot-bb_cogs_daily_report.sql inventory-v2-prep/tests/snapshot-bb_cogs_monthly_report.sql; do
 printf "set check_function_bodies=off; do \$\$ begin execute convert_from(decode('%s','base64'),'UTF8'); end \$\$;\n" "$(base64 -w0 "$f")" | psql -v ON_ERROR_STOP=1 >/dev/null
done
psql -v ON_ERROR_STOP=1 -f inventory-v2-prep/patch-finance.sql
psql -v ON_ERROR_STOP=1 -f inventory-v2-prep/tests/finance-test.sql
test "$(psql -Atc 'select count(*) from bb_inventory_v2.event')" = 0
test "$(psql -Atc 'select enabled from bb_inventory_v2.control')" = f
echo 'PASS actual report RPCs, signed COGS, Stock Settlement income, historical routing, permissions and rollback'
